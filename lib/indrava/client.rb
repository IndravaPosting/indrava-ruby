# frozen_string_literal: true

require "json"
require "net/http"
require "securerandom"
require "uri"

require_relative "errors"
require_relative "operations"
require_relative "version"

module Indrava
  DEFAULT_BASE_URL = "https://api.indrava.net"

  # What a transport answers with.
  Response = Struct.new(:status, :body, :headers)

  # Bearer auth, JSON in and out, errors, 429 retries, paging and uploads. Standard library only.
  #
  #   client = Indrava::Client.new # reads INDRAVA_API_KEY
  #   client.posts_save(action: "draft", parts: [{ text: "Hi" }], targets: [])
  class Client
    include Operations

    attr_reader :base_url

    # @param api_key [String, #call] defaults to ENV["INDRAVA_API_KEY"]; a callable gives the token per request
    # @param base_url [String] the API origin without /api/v1; defaults to ENV["INDRAVA_BASE_URL"] or https://api.indrava.net
    # @param max_retries [Integer] how often a 429 is retried, waiting for Retry-After
    # @param transport [#call] replaces the network, for tests: gets (method, url, headers, body), returns a Response
    def initialize(api_key = nil, base_url: nil, timeout: 30, max_retries: 2, transport: nil, sleeper: Kernel.method(:sleep))
      @api_key = api_key || ENV["INDRAVA_API_KEY"]
      raise ArgumentError, "Pass an API key or set INDRAVA_API_KEY" if @api_key.nil? || @api_key == ""

      @base_url = (base_url || ENV["INDRAVA_BASE_URL"] || DEFAULT_BASE_URL).chomp("/")
      @timeout = timeout
      @max_retries = max_retries
      @transport = transport || method(:net_http)
      @sleeper = sleeper
    end

    # Calls an operation by its id: `client.call("posts.get", id: "...")`.
    def call(operation, input = nil, request_headers: {}, **fields)
      verb, path, body = build_request(operation, (input || {}).merge(fields))
      extra = body ? { "Content-Type" => "application/json" } : {}
      send_request(verb, "#{@base_url}/api/v1#{path}", extra.merge(request_headers), body)
    end

    # Every item of a list that pages with `cursor` (`posts.list`, `media.list`), page after page.
    # Returns an Enumerator without a block.
    def pages(operation, input = {}, &block)
      return enum_for(:pages, operation, input) unless block

      query = input.transform_keys(&:to_s)
      query["limit"] ||= 100
      loop do
        page = call(operation, query)
        page.each(&block)
        break if page.size < query["limit"]

        query["cursor"] = page.last["id"]
      end
    end

    # Adds a file to the media library; the answer's "id" goes into a post part's `mediaIds`.
    def upload(content, name, content_type: "application/octet-stream", client_id: nil)
      boundary = SecureRandom.hex(16)
      safe = name.gsub(/["\r\n]/, "_")
      head = "--#{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"#{safe}\"\r\nContent-Type: #{content_type}\r\n\r\n"
      data = head.b + content.b + "\r\n--#{boundary}--\r\n".b
      # outside /api/v1: the one route that takes a file instead of JSON
      query = client_id ? "?clientId=#{URI.encode_www_form_component(client_id)}" : ""
      send_request("POST", "#{@base_url}/media/upload#{query}", { "Content-Type" => "multipart/form-data; boundary=#{boundary}" }, data)
    end

    private

    # The HTTP request of an operation: method, path under /api/v1 with its query, JSON body.
    def build_request(operation, input)
      op = OPERATIONS[operation] or raise ArgumentError, "Unknown operation: #{operation}"
      rest = input.transform_keys(&:to_s)
      path = op[:path].gsub(/\{(\w+)\}/) do
        value = rest.delete(Regexp.last_match(1))
        raise ArgumentError, "#{operation} needs #{Regexp.last_match(1)}" if value.nil? || value == ""

        URI.encode_www_form_component(value.to_s).gsub("+", "%20")
      end
      params = []
      body = {}
      rest.each do |name, value|
        if op[:query].include?(name)
          add_query(params, name, value)
        elsif !value.nil?
          body[name] = value
        end
      end
      path += "?#{URI.encode_www_form(params)}" unless params.empty?
      [op[:method], path, op[:method] != "GET" && !body.empty? ? JSON.generate(body) : nil]
    end

    # `a[]=1&b[c]=2`: the bracket form the API reads arrays and objects from.
    def add_query(params, name, value)
      case value
      when nil then nil
      when Array then value.each { |item| add_query(params, "#{name}[]", item) }
      when Hash then value.each { |key, item| add_query(params, "#{name}[#{key}]", item) }
      else params << [name, value.to_s]
      end
    end

    def send_request(verb, url, headers, body)
      attempt = 0
      begin
        token = @api_key.respond_to?(:call) ? @api_key.call : @api_key
        response = @transport.call(verb, url, { "Authorization" => "Bearer #{token}", "Accept" => "application/json", "User-Agent" => "indrava-ruby/#{VERSION}" }.merge(headers), body)
        raise error_for(response) if response.status >= 400

        parse(response.body)
      rescue ApiError => e
        raise unless e.status == 429 && attempt < @max_retries

        # a 429 was not processed, so repeating even a POST is safe
        @sleeper.call([e.retry_after || 2.0**attempt, 60].min)
        attempt += 1
        retry
      end
    end

    def parse(text)
      return nil if text.nil? || text.empty?

      JSON.parse(text)
    rescue JSON::ParserError
      text # exports answer CSV or Markdown
    end

    def error_for(response)
      body = begin
        response.body.to_s.empty? ? nil : JSON.parse(response.body)
      rescue JSON::ParserError
        { "message" => response.body.to_s[0, 500] }
      end
      wait = response.status == 429 ? Float(response.headers.to_h.transform_keys(&:downcase)["retry-after"], exception: false) : nil
      ApiError.new(response.status, body, retry_after: wait)
    end

    def net_http(verb, url, headers, body)
      uri = URI(url)
      request = Net::HTTPGenericRequest.new(verb, !body.nil?, true, uri.request_uri, headers)
      request.body = body if body
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = http.read_timeout = http.write_timeout = @timeout
      res = http.start { |h| h.request(request) }
      Response.new(res.code.to_i, res.body.to_s.force_encoding(Encoding::UTF_8), res.each_header.to_h)
    end
  end
end
