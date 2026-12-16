# frozen_string_literal: true

# Corundum: Rails master's core_ext/string/strip.rb (MIT). Master trims each
# line in place through the block parameter (`line[0, n] = ""` inside
# `lines.each`), which with value semantics changes only the block's copy;
# here the trimmed lines are mapped instead.
class String
  # Strips indentation in heredocs.
  def strip_heredoc
    lines = self.lines
    min_indent_len = nil

    lines.each do |line|
      next unless line.match?(/[^\r\n]/)
      indent_len = line[/\A[ \t]*/].length
      min_indent_len = indent_len if min_indent_len.nil? || indent_len < min_indent_len
    end

    return self if min_indent_len.nil? || min_indent_len.zero?

    lines.map { |line| line == "\n" ? line : line[min_indent_len..] || "" }.join
  end
end
