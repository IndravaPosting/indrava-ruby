# indrava (Ruby)

[![CI](https://github.com/IndravaPosting/indrava-ruby/actions/workflows/ci.yml/badge.svg)](https://github.com/IndravaPosting/indrava-ruby/actions/workflows/ci.yml)
[![Gem](https://img.shields.io/gem/v/indrava.svg)](https://rubygems.org/gems/indrava)

The Ruby client for the [Indrava](https://indrava.net) API: schedule and publish social media posts,
manage channels, media, approvals, the inbox and analytics. One method per API operation (all 701),
retries on 429, `net/http` only, no dependencies. Ruby 3.1 or newer.

## Install

```sh
gem install indrava
# or in a Gemfile
gem "indrava"
```

## Quickstart

```ruby
require "indrava"

client = Indrava::Client.new # reads INDRAVA_API_KEY

channels = client.channels_list
post = client.posts_save(
  action: "schedule",
  scheduledAt: "2027-01-31T09:00:00Z",
  parts: [{ text: "Hello from Indrava" }],
  targets: [{ channelId: channels.first["id"] }],
  request_headers: { "Idempotency-Key" => "launch-1" } # a retry returns the same post
)
```

## Authentication

Make an API key in the app under Developers; its scopes decide what it may call (`client.info_me`
says which). Pass it as `Indrava::Client.new("<key>")` or set `INDRAVA_API_KEY`. The key may also be
a callable returning the current token, for OAuth tokens that rotate. Without the `posts:publish`
scope a key only saves drafts.

## Usage

- `posts.save` is `client.posts_save(...)`, `analytics.overview` is `client.analytics_overview(...)`;
  `client.call("posts.get", id: "...")` does the same by operation id. Path, query and body fields
  share one set of keyword arguments (or one hash as the first argument). Extra HTTP headers go in
  `request_headers:`. Each method's comment lists its fields.
- Answers are the decoded JSON (hashes with string keys, arrays); an export answers its text.
- Errors: a refusal raises `Indrava::ApiError` with `status`, `code`, `data`, `body` and, on a 429,
  `retry_after`. A 429 is retried `max_retries:` times (default 2), waiting for `Retry-After`.
- `client.pages("posts.list", status: ["scheduled"])` is an Enumerator over every item, following the cursor (the `X-Next-Cursor` header).
- `client.wait_until_settled(post_id)` polls until every channel is done (published, failed,
  `partial`, or a draft again after its `mediaAsync` files failed) and returns the post.
- `client.upload_file(File.open("video.mp4", "rb"))` sends a file of any size through the resumable
  upload, piece by piece; `resume: upload_id` goes on after a dropped connection and a block gets
  each piece's progress. `client.import_url(url)` adds a file from a public address and
  `client.wait_for_media(id)` waits until the library has it.
- A 403 `INSUFFICIENT_SCOPE` names the missing scope in `error.data["required"]`.
- `client.upload(File.binread("photo.jpg"), "photo.jpg", content_type: "image/jpeg")` adds a file to the
  media library; pass the answer's `id` in a part's `mediaIds`.
- Another host: `Indrava::Client.new(key, base_url: "https://api.example.com")` (origin, without
  `/api/v1`) or `INDRAVA_BASE_URL`.

## Channel words

`client.resolve_channels(words)` (and `Indrava.match_channels` for one word) turns the words the CLI's `--channel` takes into channel ids: an id,
`all` (every channel but partner/broadcast ones), `all+broadcast` (those too), a channel set's name,
a platform, an `@handle` or a channel name. A word that matches several channels, or none, is an error
listing them.

It answers only ids. When the words were anything but `all` alone, add `"includeBroadcast" => true` to the post you
create, dry-run or validate with them: the API answers 400 `broadcast_not_confirmed` to a key that
sends partner broadcast channels by id without it.

## Webhooks

```ruby
begin
  event = Indrava::Webhook.verify(secret, request.raw_post, request.headers) # the raw body
rescue Indrava::WebhookVerificationError
  head :bad_request
end
puts event["data"]["postId"] if event["type"] == "post.published"
```

`Indrava::EVENT_TYPES` lists every event type and `Indrava::EVENT_FIELDS[type]` the fields of its
`data`. Signatures older than 5 minutes are refused (`tolerance:` changes that).

`examples/` has listing channels, scheduling a post with media and listing posts.

## Development

`lib/indrava/operations.rb` is generated from `openapi.json`: `ruby scripts/generate.rb` (`--check`
fails when stale). Tests: `bundle exec rake test`.

## Links

[API docs](https://indrava.forumulate.com) · [App](https://app.indrava.net) · MCP server: `https://api.indrava.net/mcp`
 · other SDKs: [indrava-python](https://github.com/IndravaPosting/indrava-python), [indrava-go](https://github.com/IndravaPosting/indrava-go)

MIT licensed.
