# A class's reader whose instance variable has another name: what's stored
# through it stays (net/smtp's authenticators)
class Auth
  def self.kinds
    @classes ||= {}
  end

  def self.kind(name) = Auth.kinds[name] = self
  def self.list
    @all ||= []
  end
end

class Plain < Auth
  kind :plain
end

class Login < Auth
  kind :login
  list << 1
end

Auth.list << 2
Auth.list.push(3)
p Auth.kinds, Login.kinds, Auth.list, Login.list, Plain.list
