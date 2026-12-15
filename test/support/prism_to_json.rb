# Test-only: dumps Prism's AST in the same shape Corundum.Parser produces.
require "prism"
require "json"

def conv(n)
  case n
  when Prism::Node
    h = { "type" => n.type.to_s, "line" => n.location.start_line }
    n.deconstruct_keys(nil).each do |k, v|
      next if k == :location || k == :node_id || k.end_with?("_loc")
      h[k.to_s] = conv(v)
    end
    h["exclude_end"] = n.exclude_end? if n.respond_to?(:exclude_end?)
    h["safe_navigation"] = n.safe_navigation? if n.is_a?(Prism::CallNode)
    h
  when Array then n.map { |x| conv(x) }
  when Symbol then n.to_s
  when String then n.dup.force_encoding("UTF-8").scrub
  when Integer, Float, true, false, nil then n
  end
end

result = Prism.parse(STDIN.read)
abort result.errors.map(&:message).join("\n") if result.errors.any?
print JSON.generate(conv(result.value))
