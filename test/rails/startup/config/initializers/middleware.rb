# a class of the initializer's own, and a local variable, which stays in the file
class Stamp
  NAME = "x-stamp"

  def initialize(app, value)
    @app = app
    @value = value
  end

  def call(env)
    status, headers, body = @app.call(env)
    headers[NAME] = @value
    [status, headers, body]
  end
end

value = [Rails.application.config.x.greeting, "stamp"].join("-")
Rails.application.config.middleware.use Stamp, value
Rails.application.config.x.order << "middleware"
