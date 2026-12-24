require "tmpdir"

module Jets::Core
  extend Memoist

  mattr_accessor :cache

  delegate :aws, :autoloaders, :config, to: :application

  @application = @app_class = nil

  attr_writer :application
  attr_accessor :app_class
  def application
    @application ||= app_class&.instance
  end

  def backtrace_cleaner
    @backtrace_cleaner ||= Jets::BacktraceCleaner.new
  end

  # The Configuration instance used to configure the Rails environment
  def configuration
    application.config
  end

  def root
    root = ENV["JETS_ROOT"].to_s
    root = Dir.pwd if root == ""
    Pathname.new(root)
  end

  # Keep the deployment name intact for stack identity, credentials and SSM.
  def env
    ENV["JETS_ENV"] = "dev" if ENV["JETS_ENV"].blank?
    name = ENV.fetch("JETS_ENV")
    @runtime_overrides = ENV.slice("RAILS_ENV", "RACK_ENV").reject { |_, value| value.blank? }
    set_runtime_defaults(name, @runtime_overrides)
    ActiveSupport::StringInquirer.new(name)
  end
  memoize :env

  # Process settings take precedence over local dotenv defaults.
  def apply_runtime_settings(values)
    name = env
    settings = values.slice("RAILS_ENV", "RACK_ENV").merge(@runtime_overrides)
    set_runtime_defaults(name, settings)
  end

  def set_runtime_defaults(name, settings)
    mode = settings["RAILS_ENV"].presence || settings["RACK_ENV"].presence || default_runtime_env(name)
    ENV["RAILS_ENV"] = settings["RAILS_ENV"].presence || mode
    ENV["RACK_ENV"] = settings["RACK_ENV"].presence || mode
  end
  private :set_runtime_defaults

  def default_runtime_env(name)
    {"dev" => "development", "prod" => "production"}.fetch(name, name)
  end

  def runtime_env
    env # Initialize defaults before Bundler or the application reads them.
    ActiveSupport::StringInquirer.new(ENV.fetch("RAILS_ENV"))
  end

  def development_target?
    env == "dev" || env.development?
  end

  def development_mode?
    development_target? && runtime_env.development? && ENV["RACK_ENV"] == "development"
  end

  def preview
    if ENV["JETS_EXTRA"].present? || ENV["JETS_ENV_EXTRA"].present?
      raise ArgumentError, "Jets 7 replaces JETS_EXTRA and JETS_ENV_EXTRA with JETS_PREVIEW. Check the target with jets info."
    end

    name = ENV["JETS_PREVIEW"]
    return unless name
    raise ArgumentError, "Invalid JETS_PREVIEW. Use a name like pr-42." unless /\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z/.match?(name)

    name
  end

  # Select Parameter Store references for a Lambda environment declaration.
  def ssm(*names)
    Jets::SsmReferences.select(names)
  end

  def app
    path = "config/project_name"
    if ENV["JETS_PROJECT_NAME"] && !ENV["JETS_PROJECT_NAME"].blank?
      ENV["JETS_PROJECT_NAME"]
    elsif File.exist?(path)
      IO.read(path).strip
    elsif parsed_project_name
      parsed_project_name
    else
      Dir.pwd.split("/").last # conventionally infer app name from current directory
    end
  end

  def stack
    [app, env, preview].compact.join("-").tr("_", "-")
  end

  # Published Dynomite 2.0.x releases call this during boot.
  def project_namespace
    unless @project_namespace_warned
      @project_namespace_warned = true
      Kernel.warn("Jets.project_namespace is deprecated. Use Jets.stack instead. If Dynomite calls it, update Dynomite when a compatible release is available.")
    end
    stack
  end

  def table_namespace
    [app, env].compact.join("-")
  end

  # Read the project name without evaluating config/application.rb twice.
  def parsed_project_name
    require "ripper"
    source = File.read(Jets.root.join("config/application.rb"))
    tree = Ripper.sexp(source) or raise ArgumentError, "Check Ruby syntax in config/application.rb"
    names = []
    collect_app_names(tree, names)
    if names.uniq.size > 1
      raise ArgumentError, "Conflicting app names in config/application.rb. Set config.app.name once."
    end
    names.first
  end
  memoize :parsed_project_name

  # Match actual assignments, ignoring comments, strings and config.app.domain.
  def collect_app_names(node, names)
    if [:assign, :opassign].include?(node.first) && app_name_field?(node[1])
      case node.last
      in [:string_literal, [:string_content, [:@tstring_content, name, _]]]
        names << name
      else
        raise ArgumentError, "Set config.app.name to a literal string in config/application.rb."
      end
    else
      node.each { |child| collect_app_names(child, names) if child.is_a?(Array) }
    end
  end

  def app_name_field?(field)
    receiver = case field
    in [:field, config, _, [:@ident, "project_name", _]]
      config
    in [:field, [:call, config, _, [:@ident, "app", _]], _, [:@ident, "name", _]]
      config
    else
      return false
    end
    # Bare config, a block parameter, or a qualified call such as Jets.config.
    [:vcall, :var_ref, :call].include?(receiver.first) && receiver.last[1] == "config"
  end
  private :collect_app_names, :app_name_field?

  # Load all application base classes and project classes
  def boot
    Jets::Booter.boot!
  end

  def build_root
    File.join(Dir.tmpdir, "jets-v7", Jets.stack)
  end
  memoize :build_root

  def logger
    @logger
  end

  def logger=(logger)
    @logger = logger
  end

  def deprecator # :nodoc:
    @deprecator ||= ActiveSupport::Deprecation.new
  end

  def version
    Jets::VERSION
  end

  # NOTE: In development this will always be 1 because the app gets reloaded.
  # On AWS Lambda, this will be ever increasing until the container gets replaced.
  @@call_count = 0
  def increase_call_count
    @@call_count += 1
  end

  def call_count
    @@call_count
  end

  def custom_domain?
    Jets.config.domain.hosted_zone_name
  end

  def process(event, context, handler)
    Jets::Processors::MainProcessor.new(event, context, handler).run
  end

  def once
    boot
    override_lambda_ruby_runtime
  end

  def override_lambda_ruby_runtime
    require "jets/overrides/lambda"
  end

  def ruby_folder
    RUBY_VERSION.split(".")[0..1].join(".") + ".0"
  end

  # used to configure internal lambda functions
  # current ruby runtime that user is running
  # IE: ruby2.5 ruby2.7
  def ruby_runtime
    version = RUBY_VERSION.split(".")[0..1].join(".")
    "ruby#{version}"
  end

  def lambda_runtime(runtime)
    return ruby_runtime if runtime.nil? || runtime.to_s == "ruby"
    return runtime.to_s if runtime.to_s.match?(/\Aruby\d+\.\d+\z/)

    raise ArgumentError, "Jets 7 requires a Ruby Lambda runtime. Got #{runtime.inspect}."
  end

  def s3_bucket
    aws.s3_bucket
  end

  def report_exception(exception)
    # See Jets::ExceptionReporting decorate_exception_with_exception_reported!
    if exception.respond_to?(:with_exception_reported?) && exception.with_exception_reported?
      return
    end

    Jets.application.turbines.each do |turbine|
      turbine.on_exception_blocks.each do |block|
        block.call(exception)
      end
    end
  end

  # Returns the ActiveSupport::ErrorReporter of the current \Jets project,
  # otherwise it returns +nil+ if there is no project.
  #
  #   Jets.error.handle(IOError) do
  #     # ...
  #   end
  #   Jets.error.report(error)
  def error
    application&.executor&.error_reporter
    # ActiveSupport.error_reporter
  end

  # Returns a Pathname object of the public folder of the current
  # \Jets project, otherwise it returns +nil+ if there is no project:
  #
  #   Jets.public_path
  #     # => #<Pathname:/Users/someuser/some/path/project/public>
  def public_path
    application && Pathname.new(application.paths["public"].first)
  end

  def autoloaders
    application.autoloaders
  end

  # It's useful to eager load and find out any error within the jets code immediately.
  # Leaving in place because think the layer of protection is good.
  # Eager load outside of a jets project can error. IE: `jets -h`
  # Eager load inside a jets project is fine.
  def eager_load_gem?
    File.exist?("config/application.rb") || ENV["JETS_TEST"] || defined?(ENGINE_ROOT) # jets project
  end
end
