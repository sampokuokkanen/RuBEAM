# Rack's middlewares: `_, headers, _ = response = @app.call(env)`, then the
# response is changed through its parts or wrapped
class W
  def initialize(b) = (@b = b)
  def inspect = "W(#{@b.inspect})"
end

def app = [200, {"a" => 1}, ["ok"]]

def head_like
  _, _, body = response = app
  body.size
  response
end
p head_like

def runtime_like
  _, headers, _ = response = app
  headers["x"] = 1
  response
end
p runtime_like

def reassigned
  a, b, c = r = app
  a = 5
  r
end
p reassigned

def underscore
  _, _, body = response = app
  p _
  [response, body]
end
p underscore

# an argument that changes the receiver: the call sees the change
# (ActionDispatch::Executor's `response << BodyProxy.new(response.pop)`)
def executor_like
  response = app
  response << W.new(response.pop)
  response
end
p executor_like

def logger_like
  status, headers, body = response = app
  body = W.new(body)
  if response.frozen?
    [status, headers, body]
  else
    response[2] = body
    response
  end
end
p logger_like

# Rack::ContentLength: a target assigned again and r's slot with it
def content_length_like
  status, headers, body = response = app
  response[2] = body = body.to_ary
  headers["content-length"] = body.sum(&:bytesize).to_s
  response
end
p content_length_like

# a yield in the arguments, to a block taking fewer parameters than given
# (ActiveSupport::ClassAttribute.update): the receiver stays
class K
  def initialize = (@v = [])
  def v = @v

  def v=(x)
    @v = x
  end
end

def update(klass)
  klass.public_send(:v=, yield(klass.public_send(:v), klass))
  klass
end
p update(K.new) { |v| v + [1] }.v
