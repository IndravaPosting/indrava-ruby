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
  # The statuses a post leaves only when a person acts.
  SETTLED = %w[published failed partial].freeze

  # Channel ids for one word as the CLI's --channel takes it: an id, "all" (every channel but
  # partner/broadcast ones), "all+broadcast" (those too), a channel set's name
  # (all its channels), or one channel by platform ("instagram"), "@handle" or name.
  # Raises Indrava::Error when the word matches several channels (or none), listing them.
  def self.match_channels(word, channels, sets)
    same = ->(a, b) { !a.to_s.empty? && a.delete_prefix("@").downcase == b.delete_prefix("@").downcase }
    # a broadcast channel fans out to partners: only "all+broadcast" or its own name sends there
    return channels.reject { |c| c["broadcast"] }.map { |c| c["id"] } if word == "all"
    return channels.map { |c| c["id"] } if word == "all+broadcast"
    return [word] if channels.any? { |c| c["id"] == word }
    set = sets.find { |x| same.(x["name"], word) }
    return set["channelIds"] if set

    found = if word.start_with?("@")
              channels.select { |c| same.(c["handle"], word) }
            else
              [channels.select { |c| c["provider"] == word },
               channels.select { |c| same.(c["name"], word) || same.(c["handle"], word) }].find(&:any?) || []
            end
    return [found[0]["id"]] if found.size == 1
    raise Error, "No channel matches \"#{word}\"" if found.empty?

    raise Error, "\"#{word}\" matches #{found.size} channels: #{found.map { |c| "#{c["id"]} (#{c["provider"]} #{c["name"]})" }.join(", ")}"
  end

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
    # `full: true` answers `[body, headers]`.
    def call(operation, input = nil, request_headers: {}, full: false, **fields)
      verb, path, body = build_request(operation, (input || {}).merge(fields))
      extra = body ? { "Content-Type" => "application/json" } : {}
      send_request(verb, "#{@base_url}/api/v1#{path}", extra.merge(request_headers), body, full: full)
    end

    # Every item of a list that pages with `cursor` (`posts.list`, `media.list`), page after page.
    # Returns an Enumerator without a block.
    def pages(operation, input = {}, &block)
      return enum_for(:pages, operation, input) unless block

      query = input.transform_keys(&:to_s)
      query["limit"] ||= 100
      loop do
        page, headers = call(operation, query, full: true)
        page.each(&block)
        # the server says where the next page starts; an older one only fills the page
        following = headers.to_h.transform_keys(&:downcase)["x-next-cursor"]
        if following && !following.empty?
          query["cursor"] = following
        else
          break if page.size < query["limit"]

          query["cursor"] = page.last["id"]
        end
      end
    end

    # Adds a file of any size through the resumable upload, piece by piece (straight to the storage
    # where the server offers it), going on from where it stopped after a dropped connection.
    # `source`: the bytes as a String, or an IO (a File is read piece by piece).
    # `resume`: the `uploadId` of an upload started earlier; the block gets
    # `{ "uploadId", "sent", "size" }` after each piece.
    def upload_file(source, name = nil, client_id: nil, resume: nil, &on_progress)
      size = source.respond_to?(:read) ? source.size : source.bytesize
      name ||= File.basename(source.path) if source.respond_to?(:path)
      read = lambda do |offset, count|
        next source.byteslice(offset, count) unless source.respond_to?(:read)

        source.seek(offset)
        source.read(count).to_s
      end
      # the resumable upload lives outside /api/v1, beside /media/upload
      base = "#{@base_url}/media/uploads"
      if resume
        id = resume
        offset = send_request("GET", "#{base}/#{id}", {}, nil)["offset"]
        chunk = 16 * 1024**2
        # a piece is 16 MB on every server so far; `direct` is found out by asking for a piece's address
        direct = begin
          send_request("GET", "#{base}/#{id}/part?offset=#{offset}", {}, nil)
          true
        rescue ApiError
          false
        end
      else
        made = send_request("POST", base, { "Content-Type" => "application/json" },
                            JSON.generate({ name: name || "upload", size: size, clientId: client_id }.compact))
        id, chunk, direct = made.values_at("id", "chunkBytes", "direct")
        offset = 0
      end
      failures = 0
      while offset < size
        piece = read.call(offset, chunk)
        begin
          if direct
            url = send_request("GET", "#{base}/#{id}/part?offset=#{offset}", {}, nil)["url"]
            # a presigned address: our bearer must not go to the store
            put = @transport.call("PUT", url, {}, piece)
            raise ApiError.new(put.status, { "message" => "The storage refused a piece" }) if put.status >= 400

            offset += piece.bytesize
          else
            answer = begin
              send_request("PATCH", "#{base}/#{id}", { "Upload-Offset" => offset.to_s, "Content-Type" => "application/offset+octet-stream" }, piece)
            rescue ApiError => e
              # 409: the server has more or less than we thought; it says how much
              raise unless e.status == 409

              e.body
            end
            offset = (answer.is_a?(Hash) && answer["offset"]) || offset
          end
          failures = 0
        rescue StandardError => e
          raise if e.is_a?(ApiError) && e.status < 500 && e.status != 429

          failures += 1
          raise if failures > 5

          @sleeper.call(2**failures)
          # where the server is now: a piece that arrived before the line dropped is not sent again
          offset = send_request("GET", "#{base}/#{id}", {}, nil)["offset"]
        end
        on_progress&.call({ "uploadId" => id, "sent" => offset, "size" => size })
      end
      send_request("POST", "#{base}/#{id}/complete", {}, nil)
    end

    # Adds a file from a public address (`POST /media/import`).
    def import_url(url, **options)
      call("media.importUrl", options.merge(url: url))
    end

    # The file once the library has it: waits while `GET /media/{id}` answers 404.
    def wait_for_media(id, timeout: 600, interval: 2)
      wait_for("media #{id}", timeout, interval) do
        call("media.get", id: id)
      rescue ApiError => e
        raise unless e.status == 404
      end
    end

    # The post once every channel is done: published, failed, partly published, or a draft again
    # after its `mediaAsync` files failed. Polls `GET /posts/{id}` with a growing pause (from
    # `interval` seconds to 30); the targets carry `remoteUrl`, `error` and `errorCode`.
    # Raises Indrava::Error when `timeout` seconds pass first.
    def wait_until_settled(post_id, timeout: 600, interval: 2)
      wait_for("post #{post_id}", timeout, interval) do
        post = call("posts.get", id: post_id)
        # a draft with a problem: its `mediaAsync` files could not be fetched
        post if SETTLED.include?(post["status"]) || (post["status"] == "draft" && post["draftProblem"])
      end
    end

    # Channel ids for words as Indrava.match_channels takes them, without duplicates.
    # Only ids come back: when the words were anything but "all" alone, add "includeBroadcast" => true
    # to the post, or the API answers 400 broadcast_not_confirmed for a partner channel.
    def resolve_channels(words)
      channels = call("channels.list", status: "active")
      sets = begin
        call("channelSets.list")
      rescue ApiError
        []
      end
      words.flat_map { |w| Indrava.match_channels(w, channels, sets) }.uniq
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

    def wait_for(what, timeout, interval)
      clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      deadline = clock.call + timeout
      loop do
        found = yield
        return found unless found.nil?
        raise Error, "Timed out waiting for #{what}" if clock.call + interval > deadline

        @sleeper.call(interval)
        interval = [interval * 1.5, 30].min
      end
    end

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

    def send_request(verb, url, headers, body, full: false)
      attempt = 0
      begin
        token = @api_key.respond_to?(:call) ? @api_key.call : @api_key
        response = @transport.call(verb, url, { "Authorization" => "Bearer #{token}", "Accept" => "application/json", "User-Agent" => "indrava-ruby/#{VERSION}" }.merge(headers), body)
        raise error_for(response) if response.status >= 400

        full ? [parse(response.body), response.headers] : parse(response.body)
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
