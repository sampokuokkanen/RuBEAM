class ThingsController < ApplicationController
  def index = render(plain: "#{controller_name} #{params[:id]}")
  def show = render(plain: "#{action_name} #{params[:id]} #{params[:part_id]}")
end
