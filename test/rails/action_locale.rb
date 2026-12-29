# A locale set while an action runs is the one its templates, layout and partials are
# looked up in, wherever it's set, and only that action's
require "action_controller"
require "action_view"
require "stringio"

module Rails
  class Railtie; end
end

I18n.available_locales = [:en, :fi]
VIEWS = File.expand_path("locale_views", __dir__)
class ApplicationController < ActionController::Base
  self.view_paths = [VIEWS]
  layout "application"
end

class PagesController < ApplicationController
  around_action(only: :around) { |_, action| I18n.with_locale(params[:locale] || I18n.default_locale, &action) }
  before_action(only: :before) { I18n.locale = :fi }

  def show = nil
  def around = render(:show)
  def before = render(:show)
  def inside = I18n.with_locale(:fi) { render :show }

  def after
    I18n.with_locale(:fi) { @seen = lookup_context.locale }
    @now = lookup_context.locale
    render inline: "<%= [@seen, @now, lookup_context.locale].inspect %>", layout: false
  end

  def context
    lookup_context.locale = :fi
    render inline: "<%= [I18n.locale, lookup_context.locale].inspect %> <%= render 'part' %>", layout: false
  end

  def another
    other = ActionView::LookupContext.new([VIEWS])
    other.locale = :fi
    render inline: "<%= [I18n.locale, lookup_context.locale].inspect %>", layout: false
  end

  def raises
    I18n.locale = :xx
  rescue I18n::InvalidLocale => e
    render plain: "#{e.class} #{I18n.locale} #{lookup_context.locale}"
  end

  def nested
    inner = I18n.with_locale(:fi) { InnerController.render(:show) }
    render plain: "#{inner.strip} #{lookup_context.locale}"
  end

  def config
    I18n.config.locale = :fi
    render :show
  end
end

class InnerController < PagesController
  def self.controller_path = "pages"
end

ROUTES = ActionDispatch::Routing::RouteSet.new
ACTIONS = %w[show around before inside after context another raises nested config]
ROUTES.draw { ACTIONS.each { |a| get "/#{a}", to: "pages##{a}" } }

def visit(path)
  path, query = path.split("?")
  env = { "REQUEST_METHOD" => "GET", "PATH_INFO" => path, "QUERY_STRING" => query.to_s, "SCRIPT_NAME" => "", "SERVER_NAME" => "localhost",
    "SERVER_PORT" => "80", "HTTP_HOST" => "localhost", "rack.url_scheme" => "http", "rack.input" => StringIO.new(""), "rack.errors" => STDERR }
  puts "#{path}?#{query}: #{ROUTES.call(env)[2].to_ary.join.gsub(/\s+/, " ")}"
  puts "  then #{I18n.locale}"
  I18n.locale = :en
end

visit "/around?locale=fi"
visit "/around"
ACTIONS.each { |a| visit "/#{a}" }

# (a thread has its own)
Thread.new { I18n.locale = :fi; visit "/show" }.join
visit "/show"
