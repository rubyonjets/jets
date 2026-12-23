require "kramdown"

# Handles mimicing of API Gateway to Lambda function call locally
# Logic in the opposite direction: Jets::Controller::Handler::Apigw#rack_vars
module Jets::Controller::Middleware
  class Mimic
    def initialize(app)
      @app = app
    end

    def call(env)
      matcher = Jets::Router::Matcher.new
      route = matcher.find_by_env(env) # simpler version does not check constraints
      return not_found(env) unless route

      # Make instance available so we dont not have to pass it around.
      # Also important to assign to instance variables so values are memoized in variables
      # So the mimic logic work because @env.merge! does not happened
      # until end. We do not want apigw.controller to create a new controller instance
      # with a different object_id
      apigw = Apigw.new(route, env) # takes rack env and converts to API Gateway event structure
      @controller = apigw.controller
      @meth = apigw.meth
      @event = apigw.event
      @context = apigw.context

      route = matcher.find_by_request(@controller.request) # need request object to check constraints
      return not_found(env) unless route

      if route.to == "jets/mount#call" # mount route
        status, headers, body = @controller.dispatch! # jets/mount_controller
        [status, headers, body]
      else # Normal Jets request
        if env["jets.function_url"] || !on_aws?(env)
          env.merge!(
            "jets.controller" => @controller, # mimic controller instance
            "jets.context" => @context,    # mimic context
            "jets.event" => @event,      # mimic event
            "jets.meth" => @meth
          )
        end
        @app.call(env) # goes to all middleware all the way to Jets::Controller::Middleware::Main
      end
    end

    def on_aws?(env)
      return true if ENV["ON_AWS"]
      return false if Jets.env.test? # usually with test we're passing in full API Gateway fixtures with the HTTP_X_AMZN_TRACE_ID
      return false if ENV["JETS_ELB"] # If we're using an ELB and Jets is inside a container running jets server, we don't want to pretend we're on AWS.
      on_cloud9 = !!(env["HTTP_HOST"] =~ /cloud9\..*\.amazonaws\.com/)
      !!env["HTTP_X_AMZN_TRACE_ID"] && !on_cloud9
    end

    def routes_error_message(env)
      message = "<h2>404 Error: Route #{env["PATH_INFO"].sub("/", "")} not found</h2>"
      if Jets.development_mode?
        message << "<p>Here are the routes defined in your application:</p>"
        message << routes_table.to_s
      end
      message
    end

    def not_found(env)
      return [404, {"Content-Type" => "text/plain"}, ["Not Found"]] if env["jets.function_url"]
      raise Jets::Controller::RoutingError, "No route matches #{env["PATH_INFO"].inspect}"
    end
  end
end
