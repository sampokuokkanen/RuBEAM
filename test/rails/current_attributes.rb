# ActiveSupport::CurrentAttributes: attributes, defaults, methods of its own,
# super into an attribute's writer, delegation, set, reset and threads
require "active_support"
require "active_support/current_attributes"
require "active_support/core_ext/module/delegation"

Person = Struct.new(:name, :admin) do
  def host = "#{name}.example.com"
end

class Current < ActiveSupport::CurrentAttributes
  attribute :session, :user
  attribute :count, default: 0
  attribute :tags, default: -> { ["new"] }

  delegate :host, to: :user, prefix: true, allow_nil: true
  before_reset { puts "resetting #{user&.name.inspect}" }
  resets { puts "reset #{user.inspect}" }

  def session=(value)
    super(value)
    self.user = value[:user] if value
  end

  def admin? = !!user&.admin
  def greet(greeting, mark: "!") = "#{greeting} #{user&.name || "you"}#{mark} #{yield if block_given?}"

  private
    def secret = "secret"
end

class Other < Current
  attribute :extra, default: "more"
end

p Current.user, Current.count, Current.tags, Current.user_host
Current.session = { user: Person.new("ann", true) }
p Current.user.name, Current.admin?, Current.user_host, Current.greet("hi", mark: "?") { "there" }
Current.count += 1
Current.tags << "changed"
Current.tags += ["again"]
p Current.count, Current.tags.last, Current.instance.user.name, Current.attributes.keys

Current.set(user: Person.new("bob"), count: 10) { p Current.user.name, Current.count }
p Current.user.name, Current.count
p Thread.new { [Current.user, Current.count] }.value

p Other.user, Other.extra
Other.user = Person.new("eve")
p Other.user.name, Current.user.name

begin
  Current.secret
rescue NoMethodError => e
  puts e.message[/private method 'secret'/]
end
p Current.respond_to?(:user_host), Current.respond_to?(:nothing)
begin
  Current.attribute :reset
rescue ArgumentError => e
  puts e.message
end

Current.reset
p Current.user, Current.count, Current.tags, Other.user.name
Current.user = Person.new("zoe")
ActiveSupport::CurrentAttributes.clear_all
p Current.user, Other.user
