# A gem's file that adds to another library's class, if the program has it
module Http
  class Request
    def path = "/x"
  end
end
module Located
  def location = "at #{path}"
end
module Named
  def named = "a #{name}"
end
Http::Request.__send__(:include, Located) if defined?(Http::Request)
Http::Other.__send__(:include, Located) if defined?(Http::Other)
if defined?(Http)
  Http::Request.extend(Named)
end
p Http::Request.new.location, Http::Request.include?(Located), Http::Request.named
