# frozen_string_literal: true

require "minitest/autorun"
require "openssl"
require "indrava"

class ClientTest < Minitest::Test
  # A transport that answers in order and records the requests.
  def fake(*answers)
    seen = []
    transport = lambda do |verb, url, headers, body|
      seen << { verb: verb, url: url, headers: headers, body: body }
      answer = answers[seen.size - 1]
      answer.is_a?(Indrava::Response) ? answer : Indrava::Response.new(200, answer.is_a?(String) ? answer : JSON.generate(answer), {})
    end
    [transport, seen]
  end

  def client(transport, **options)
    Indrava::Client.new("secret", base_url: "http://x/", transport: transport, sleeper: ->(_) {}, **options)
  end

  def test_every_operation_has_a_method
    methods = Indrava::Operations.instance_methods(false)
    assert_equal 270, Indrava::OPERATIONS.size
    assert_equal Indrava::OPERATIONS.size, methods.size
    assert_respond_to client(->(*) {}), :posts_save
  end

  def test_call_sends_bearer_and_json
    transport, seen = fake({ "id" => "p1" })
    out = client(transport).posts_save(action: "draft", parts: [{ text: "x" }], targets: [], request_headers: { "Idempotency-Key" => "k" })
    assert_equal({ "id" => "p1" }, out)
    request = seen.first
    assert_equal ["POST", "http://x/api/v1/posts"], request.values_at(:verb, :url)
    assert_equal "Bearer secret", request[:headers]["Authorization"]
    assert_equal "k", request[:headers]["Idempotency-Key"]
    assert_equal "draft", JSON.parse(request[:body])["action"]
  end

  def test_path_and_query
    transport, seen = fake({}, [])
    c = client(transport)
    c.posts_get(id: "a/b")
    c.posts_list(status: %w[draft failed], limit: 5)
    assert_equal "http://x/api/v1/posts/a%2Fb", seen[0][:url]
    assert_includes seen[1][:url], "status%5B%5D=draft"
    assert_nil seen[1][:body]
    assert_raises(ArgumentError) { c.posts_get }
    assert_raises(ArgumentError) { c.call("nope.nope") }
  end

  def test_key_comes_from_the_environment
    saved = ENV.delete("INDRAVA_API_KEY")
    assert_raises(ArgumentError) { Indrava::Client.new }
    ENV["INDRAVA_API_KEY"] = "envkey"
    transport, seen = fake({})
    c = Indrava::Client.new(transport: transport)
    c.info_me
    assert_equal "https://api.indrava.net/api/v1/me", seen[0][:url]
    assert_equal "Bearer envkey", seen[0][:headers]["Authorization"]
  ensure
    saved ? ENV["INDRAVA_API_KEY"] = saved : ENV.delete("INDRAVA_API_KEY")
  end

  def test_error_carries_status_code_and_body
    transport, = fake(Indrava::Response.new(403, '{"code":"FORBIDDEN","message":"no"}', {}))
    error = assert_raises(Indrava::ApiError) { client(transport).info_me }
    assert_equal [403, "FORBIDDEN", "no"], [error.status, error.code, error.message]
    assert_equal "FORBIDDEN", error.body["code"]
  end

  def test_429_is_retried_after_retry_after
    slow = Indrava::Response.new(429, '{"code":"RATE"}', { "Retry-After" => "7" })
    transport, seen = fake(slow, { "id" => "me" })
    waits = []
    c = Indrava::Client.new("k", base_url: "http://x", transport: transport, sleeper: ->(s) { waits << s })
    assert_equal({ "id" => "me" }, c.info_me)
    assert_equal [7.0], waits
    assert_equal 2, seen.size
  end

  def test_429_gives_up_after_max_retries
    slow = Indrava::Response.new(429, "{}", { "retry-after" => "1" })
    transport, seen = fake(slow, slow, slow)
    error = assert_raises(Indrava::ApiError) { client(transport, max_retries: 2).info_me }
    assert_equal [429, 1.0, 3], [error.status, error.retry_after, seen.size]
  end

  def test_text_answers_are_returned_as_text
    transport, = fake("a,b\n1,2")
    assert_equal "a,b\n1,2", client(transport).posts_export
  end

  def test_pages_follow_the_cursor
    transport, seen = fake([{ "id" => "a" }, { "id" => "b" }], [{ "id" => "c" }])
    ids = client(transport).pages("posts.list", limit: 2).map { |p| p["id"] }
    assert_equal %w[a b c], ids
    assert_includes seen[1][:url], "cursor=b"
  end

  def test_upload
    transport, seen = fake({ "id" => "m1" })
    client(transport).upload("data", "a.png", content_type: "image/png", client_id: "c 1")
    assert_equal "http://x/media/upload?clientId=c+1", seen[0][:url]
    assert_includes seen[0][:body], 'filename="a.png"'
    assert_match(/\Amultipart\/form-data; boundary=/, seen[0][:headers]["Content-Type"])
  end
end

class WebhookTest < Minitest::Test
  KEY = "topsecretkey"
  SECRET = "whsec_#{[KEY].pack("m0")}"

  def headers(body, ts = 1_800_000_000)
    mac = OpenSSL::HMAC.digest("SHA256", KEY, "msg_1.#{ts}.#{body}")
    { "Webhook-Id" => "msg_1", "Webhook-Timestamp" => ts.to_s, "Webhook-Signature" => "v1,AAAA v1,#{[mac].pack("m0")}" }
  end

  def test_verify
    body = '{"type":"post.failed"}'
    now = Time.at(1_800_000_000)
    assert_equal "post.failed", Indrava::Webhook.verify(SECRET, body, headers(body), now: now)["type"]
    assert_raises(Indrava::WebhookVerificationError) { Indrava::Webhook.verify(SECRET, "#{body} ", headers(body), now: now) }
    assert_raises(Indrava::WebhookVerificationError) { Indrava::Webhook.verify(SECRET, body, headers(body), now: now + 1000) }
    assert_raises(Indrava::WebhookVerificationError) { Indrava::Webhook.verify(SECRET, body, {}, now: now) }
  end
end
