require "indrava"

client = Indrava::Client.new # reads INDRAVA_API_KEY
client.channels_list.each { |c| puts [c["id"], c["provider"], c["name"]].join(" ") }
