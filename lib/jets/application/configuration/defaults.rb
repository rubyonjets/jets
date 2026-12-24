class Jets::Application::Configuration < ::Jets::Engine::Configuration
  # These are Jets specific defaults. The other defaults in Configuration come from using Rails components.
  module Defaults
    extend ActiveSupport::Concern

    attr_reader :api_defaults, :cfn_defaults, :function_defaults, :mode
    attr_accessor :api,
      :package_type,
      :api_mode,
      :app,
      :build,
      :cfn,
      :cloudfront,
      :controllers,
      :deploy,
      :domain,
      :environment,
      :events,
      :filter_parameters,
      :function,
      :function_url,
      :gems,  # deprecated
      :helpers_paths,
      :helpers,
      :iam_policy,
      :ignore_paths,
      :inflections,
      :lambda,
      :logger,
      :logging,
      :managed_iam_policy,
      :pro,
      :routes,
      :s3_event

    # Jets 5 and early Jets 7 apps use the same setting under its old name.
    def project_name
      app.name
    end

    def project_name=(value)
      app.name = value
    end

    # Jets 5 generated this setting for job-only apps.
    class LegacyPrewarm
      def enable=(value)
        unless value == false
          raise Jets::Error, "Jets 7 does not support prewarming. Remove config.prewarm.enable and review your warm-up requirements."
        end

        @disabled = true
        warn "Jets 7 ignores config.prewarm.enable = false. You can remove this setting."
      end

      %i[rate public_ratio].each do |setting|
        define_method("#{setting}=") do |_value|
          @tuned = true
          warn "Jets 7 ignores config.prewarm.#{setting}. You can remove this setting."
        end
      end

      def validate!
        if @tuned && !@disabled
          raise Jets::Error, "Jets 7 does not support prewarming. Review config.prewarm before deploying."
        end
      end
    end

    class LegacyRuby
      def check=(value)
        raise Jets::Error, "Remove config.ruby.check. Jets 7 checks the Ruby runtime automatically." unless value == false

        warn "Jets 7 ignores config.ruby.check = false. Ruby runtime checks still apply."
      end
    end

    def ruby
      @ruby ||= LegacyRuby.new
    end

    def prewarm
      @prewarm ||= LegacyPrewarm.new
    end

    def mode=(value)
      unless %w[api job].include?(value.to_s)
        raise Jets::Error, "Jets 7 supports API and job modes. Review cookie and CSRF settings before moving to API mode. Use Jetway for a full web app."
      end
      @mode = value.to_s
    end

    def initialize(*)
      Jets::Dotenv.load!
      super
      @api = ActiveSupport::OrderedOptions.new
      @api.api_key_required = false # Turn off API key required
      @api.authorization_type = "NONE"
      @api.authorizers = ActiveSupport::OrderedOptions.new
      @api.authorizers.default_token_source = "Auth" # method.request.header.Auth
      @api.auto_replace = nil # https://github.com/boltops-tools/jets/issues/391
      @api.binary_media_types = ["multipart/form-data"]

      @api.cors = default_cors
      @api.endpoint_policy = nil # required when endpoint_type is EDGE
      @api.endpoint_type = "EDGE" # PRIVATE, EDGE, REGIONAL
      @api.vpc_endpoint_ids = nil

      @api_defaults = @api.deep_dup
      @api_mode = nil
      @package_type = "zip"

      @app = ActiveSupport::OrderedOptions.new
      @app.domain = nil

      @build = ActiveSupport::OrderedOptions.new
      @build.prebundle_copy = []

      @cfn = ActiveSupport::OrderedOptions.new
      @cfn.build = ActiveSupport::OrderedOptions.new
      @cfn.build.controllers = "one_lambda_for_all_controllers"
      @cfn.build.resource_tags = {} # tags to add to all resources
      @cfn.build.routes = nil
      @cfn_defaults = @cfn.deep_dup

      @controllers = ActiveSupport::OrderedOptions.new
      @controllers.default_protect_from_forgery = nil

      @deploy = ActiveSupport::OrderedOptions.new
      @deploy.stagger = ActiveSupport::OrderedOptions.new
      @deploy.stagger.enabled = false
      @deploy.stagger.batch_size = 10

      # Opt in separately from the legacy API Gateway domain settings.
      @function_url = ActiveSupport::OrderedOptions.new
      @cloudfront = ActiveSupport::OrderedOptions.new
      @cloudfront.enabled = false
      @domain = ActiveSupport::OrderedOptions.new
      @domain.base_path = "" # empty path represents root
      @domain.endpoint_type = "REGIONAL" # EDGE or REGIONAL. Default to EDGE because CloudFormation update is faster
      @domain.route53 = true

      @environment = ActiveSupport::OrderedOptions.new

      @events = ActiveSupport::OrderedOptions.new

      @events.dynamodb = ActiveSupport::OrderedOptions.new
      @events.dynamodb.table_namespace = true # true will use Jets.table_name
      @events.dynamodb.table_namespace_separator = "_"

      # Keep the old option groups so export can point out ignored settings.
      @events.s3 = ActiveSupport::OrderedOptions.new
      @s3_event = ActiveSupport::OrderedOptions.new

      @filter_parameters = []

      # default function.memory_size memory setting based on:
      # https://medium.com/epsagon/how-to-make-lambda-faster-memory-performance-benchmark-be6ebc41f0fc
      @function = ActiveSupport::OrderedOptions.new
      @function.ephemeral_storage = {size: 512} # megabytes
      @function.memory_size = 1536
      @function.timeout = 30
      @function_defaults = @function.deep_dup

      # Old deprecated
      @gems = ActiveSupport::OrderedOptions.new
      @gems.clean = false
      @gems.disable = false
      @gems.source = "https://api.serverlessgems.com/api/v1"
      # New
      @pro = ActiveSupport::OrderedOptions.new
      @pro.disable = false

      @helpers = ActiveSupport::OrderedOptions.new
      @helpers.host = nil # nil by default. Other examples: https://myurl.com:8888
      @helpers_paths = []

      @inflections = ActiveSupport::OrderedOptions.new
      @inflections.irregular = {}

      # Custom user lambda layers
      @lambda = ActiveSupport::OrderedOptions.new
      @lambda.layers = []

      @logger = ActiveSupport::Logger.new($stderr)
      @logger.formatter = ActiveSupport::Logger::SimpleFormatter.new # jets v5 default: no timestamps
      @logger.level = :debug # Logger::DEBUG - default to debug for development mode and to see ActionMailer logs

      @logging = ActiveSupport::OrderedOptions.new
      @logging.event = false # jets v5 behavior

      @mode = nil # Preserve routes for existing apps with no explicit mode.
      @iam_policy = []
      @managed_iam_policy = []

      @routes = ActiveSupport::OrderedOptions.new
      @routes.allow_sibling_conflicts = true # users/:id and users/:user_id/articles
    end

    # nil selects the CLI defaults. An explicit [] removes them.
    attr_reader :default_iam_policy

    def default_iam_policy=(policy)
      raise Jets::Error, "Set config.default_iam_policy to an array or statement." if policy.nil?
      @default_iam_policy = policy
    end

    def managed_policy_definitions
      raise Jets::Error, "Use config.managed_iam_policy instead of config.managed_policy_definitions."
    end

    def managed_policy_definitions=(value)
      return managed_policy_definitions unless value.is_a?(Array) && value.empty?

      warn "Jets 7 ignores config.managed_policy_definitions = []. You can remove this setting."
    end

    def default_cors
      !!Gem.loaded_specs.detect do |gem_name, spec|
        gem_name == "rack-cors"
      end
    end

    class_methods do
      def default_iam_policy
        raise Jets::Error, "Jets 7 generates IAM roles in the CLI. Review your app's permissions before migrating."
      end
    end

    def load_defaults(target_version)
      load_rails_defaults "7.0"

      case target_version.to_s
      when "5.0", "7.0"
        @host_authorization = {exclude: ->(request) do
          request.host =~ /localhost/ || request.domain == "amazonaws.com"
        end}
      end
    end
  end
end
