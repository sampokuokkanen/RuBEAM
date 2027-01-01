class Theme
  class Style < Hash
    def initialize(theme, hsh = {})
      super()
      @theme = theme
      merge!(hsh)
    end
    [:fg, :bg].each do |mode|
      define_method mode do
        return self[mode] unless @theme
        @theme.palette(self[mode]) if self[mode]
      end
    end
    def render(selector, &b)
      return enum_for(:render, selector).to_a.join("\n") unless b
      return if empty?
      yield "#{selector} {"
      rendered_rules.each { |rule| yield "  #{rule};" }
      yield "}"
    end
    def rendered_rules(&b)
      return enum_for(:rendered_rules) unless b
      yield "color: #{fg}" if fg
      yield "bold" if self[:bold]
      (self[:rules] || []).each(&b)
    end
  end
  def self.palette(x) = "##{x}"
end
s = Theme::Style.new(Theme, {fg: 1, bold: true, rules: ["a"]})
p s.fg, s.bg, s.rendered_rules.to_a
puts s.render(".x")
s.render(".y") { |l| puts l }
Theme::Style.new(Theme).render("z") { |l| puts l }
