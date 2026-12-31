# A folder of the application's whose name is a class (app/models/admin.rb and app/controllers/admin/reports/)
require_relative "folders_app/config/application"
Rails.application.initialize!
require "rack/mock"
p Admin.new.two, Admin.class, Admin::Reports.class
p Rack::MockRequest.new(Rails.application).get("/d").body
