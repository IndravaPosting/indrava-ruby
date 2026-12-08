require "indrava"

client = Indrava::Client.new
client.pages("posts.list", status: ["scheduled"]).each { |post| puts [post["id"], post["scheduledAt"]].join(" ") }
