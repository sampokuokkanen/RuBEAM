# Fetch the pages once from a running server: status, type, size, and one page.
require "net/http"
port = ENV["PORT"] || "9378"
(ENV["PAGES"]&.split || %w[/posts /posts/3 /posts/99]).each do |path|
  r = Net::HTTP.get_response(URI("http://127.0.0.1:#{port}#{path}"), "X-Admin" => "yes")
  puts "#{path} #{r.code} #{r["content-type"]} #{r.body.bytesize}"
  puts r.body if path == "/posts/3"
end
