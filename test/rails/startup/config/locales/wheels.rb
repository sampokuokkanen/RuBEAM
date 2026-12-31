# translations made in Ruby
wheels = 2 + 2
{ en: :en }.to_h do |_, to|
  [to, { wheels: "#{wheels} wheels", greet: ->(_, options) { "Hello #{options[:name]}" } }]
end
