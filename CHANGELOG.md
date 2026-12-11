# Changelog

## 0.2.3 (2026-12-11)

- Channel post templates: `GET`/`PUT`/`DELETE /channels/{channelId}/template`.
- `copy` on posts (create, dry run, validate, get, list): stored copy variants.
- `standard.firstCommentPin` (pin the first comment, reported `not_supported` per platform) and
  `shortenToFit`; target setting `inboxCaption` (TikTok inbox uploads).
- Link domains: `POST /links/domains/{host}/dns/cloudflare` sets the DNS records, `GET /dns/domain-connect` links to a Domain Connect flow;
  the setup snippets changed (visitor IP and country forwarded).
- 694 operations (was 689).
- `Indrava.match_channels(word, channels, sets)` and `client.resolve_channels(words)`: channel ids for the words the CLI's
  `--channel` takes (an id, `all`, a channel set's name, a platform, `@handle` or name); a word
  that matches several channels, or none, is an error listing them.

## 0.2.2 (2026-12-11)

- Webhook events, generated from the spec's `webhooks`: `Indrava::EVENT_TYPES` (every event type)
  and `Indrava::EVENT_FIELDS` (each event's `data` fields and their types).

## 0.2.1

- `GET /links/domains/{host}/setup`: the setup snippets for a short-link domain (proxy or redirect).
- Link domains take and answer `pathPrefix` and `mode` (short links on a path of your own domain).
- `firstCommentDelayMinutes`: post the first comment a set number of minutes after the post.
- Preview parts carry `kind` (post, comment or reply).
- Channels answer `expiresAt` and `statusReason`; the API sends a `channel.expiring` webhook
  before a channel's access runs out.
- `GET /channels/{channelId}/options/{field}`: live options for a provider field.
- 689 operations (was 686).

## 0.2.0

- Every operation of the live API: 686 (was 270).
- `upload_file` (resumable upload of any size, `resume:`, progress block), `import_url`,
  `wait_for_media`, `wait_until_settled`; `call(..., full: true)` answers `[body, headers]`.
- `pages` follows the `X-Next-Cursor` header the server sends.
- `INSUFFICIENT_SCOPE` (403) names the missing scope in `ApiError#data["required"]`.
- Breaking: `limits_channel` answers `{"limits", "credits"}` instead of a bare array.
- Post statuses now include `partial` and `media_pending`; short links are opt-in
  (`standard.links.shorten`, a target's `settings.links.shorten`, or `links_update_settings`).

## 0.1.0

- Initial release: one method per operation of the Indrava public API (270 operations), generated from the OpenAPI file.
