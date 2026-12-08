# Uploads a picture and schedules a post with it. Usage: ruby schedule_post.rb photo.jpg <channelId>
require "indrava"

client = Indrava::Client.new
path, channel_id = ARGV
media = client.upload(File.binread(path), File.basename(path), content_type: "image/jpeg")
post = client.posts_save(
  action: "schedule", # needs the posts:publish scope; "draft" does not
  scheduledAt: "2027-01-31T09:00:00Z",
  parts: [{ text: "Hello from the Ruby SDK", mediaIds: [media["id"]] }],
  targets: [{ channelId: channel_id }],
  request_headers: { "Idempotency-Key" => "ruby-example-1" } # a retry returns the same post
)
p post
