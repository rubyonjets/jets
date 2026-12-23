# frozen_string_literal: true

class Jets::InfoController < Jets::ApplicationController # :nodoc:
  prepend_view_path ActionDispatch::DebugView::RESCUES_TEMPLATE_PATH
  layout -> { request.xhr? ? false : "jets/info" }

  before_action :require_local!

  def index
    redirect_to action: :routes
  end

  def properties
    @properties, @lists = Jets::Info.properties.partition { |_, value| !value.is_a?(Array) }
    @page_title = "Properties"
  end

  def routes
    if (path = params[:path])
      path = URI::DEFAULT_PARSER.escape path
      normalized_path = with_leading_slash path
      render json: {
        exact: match_route { |route| route.match normalized_path },
        fuzzy: match_route { |route| route.spec.to_s.match path }
      }
    else
      help = Jets::Router::Help.new
      routes = help.routes
      @route_sets = [[nil, routes]]
      @route_sets.concat(help.engines.to_a) if routes.any?(&:engine?)
      @page_title = "Routes"
    end
  end

  private

  def match_route
    _routes.routes.filter_map { |route| route.path.spec.to_s if yield route.path }
  end

  def with_leading_slash(path)
    ("/" + path).squeeze("/")
  end
end
