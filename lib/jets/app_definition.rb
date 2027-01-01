require "tempfile"

# Run in a fresh Bundler process. Application boot and DSL registration are
# process-wide. The Go CLI reads the resulting definition after Ruby exits.
class Jets::AppDefinition
  SCHEMA_VERSION = 1

  def self.export(path)
    Thread.current[:jets_exporting] = true
    validate_source!
    Jets.boot
    data = new.to_h
    return yield(JSON.generate(data)) if block_given?

    # Older CLIs read a temporary file. Never persist selected ENV values.
    if [data[:web], *data[:jobs], *data[:functions]].any? { |fn| fn[:environment]&.any? }
      raise Jets::Error, "Update the Jets CLI to deploy Lambda environment variables."
    end
    Tempfile.create(".jets-definition-", File.dirname(path)) do |file|
      file.puts JSON.pretty_generate(data)
      file.close
      File.rename(file.path, path)
    end
  ensure
    Thread.current[:jets_exporting] = nil
  end

  def self.exporting?
    Thread.current[:jets_exporting] == true
  end

  def self.validate_source!
    unsupported = Dir.glob("app/{rules,authorizers,shared}/**/*.rb", base: Jets.root)
    # Never boot orphaned shared code before a group owns its declarations.
    if unsupported.any? { |path| path.start_with?("app/shared/resources/") }
      unsupported.reject! { |path| path.match?(%r{\Aapp/shared/(resources|extensions|functions)/[a-z][a-z0-9_]*\.rb\z}) }
    end
    return if unsupported.empty?

    raise Jets::Error, "Unsupported file #{unsupported.first} in app definition v1. Keep the original stack until you have migrated its resources."
  end

  def to_h
    validate_configuration!
    # Export can run with eager loading disabled. Evaluate controller declarations
    # now so legacy authorization fails before the CLI contacts AWS.
    web = {enabled: Jets.config.mode != "job" && !Jets::Router.no_routes?}
    web.merge!(@function_settings) if web[:enabled]
    if Jets.config.mode != "job"
      Dir.glob("app/controllers/**/*_controller.rb", base: Jets.root).each do |path|
        controller_settings!(web, Jets::Klass.from_path(path))
      end
    end
    groups = shared_groups
    functions = Dir.glob("app/functions/**/*.rb", base: Jets.root).map do |path|
      @function_settings.merge(path: SimpleFunction.read(path))
    end
    functions.concat(shared_functions(groups))
    data = {
      schema_version: SCHEMA_VERSION,
      framework_version: Jets::VERSION,
      app: Jets.app,
      runtime: Jets.lambda_runtime(Jets.config.function.runtime),
      web: web,
      jobs: jobs
    }
    data[:functions] = functions unless functions.empty?
    data[:resource_tags] = @resource_tags unless @resource_tags.empty?
    data.merge!(application_permissions)
    if groups.any?
      data[:shared] = groups.flat_map do |group|
        group.resources.map do |key, entry|
          entry.to_h.compact.merge(group: group.name, key: key.camelize)
        end
      end
      data[:groups] = groups.map(&:declarations)
    end
    data[:vpc_config] = @app_vpc if @app_vpc
    url = Jets.config.function_url
    unless url.is_a?(Hash) && (url.keys - [:auth_type]).empty?
      raise Jets::Error, "Only config.function_url.auth_type is supported."
    end
    if url.key?(:auth_type)
      auth = url[:auth_type].to_s.upcase
      unless %w[NONE AWS_IAM].include?(auth)
        raise Jets::Error, "Set config.function_url.auth_type to :none or :aws_iam."
      end
      data[:web][:auth_type] = auth
    end
    edge = Jets.config.cloudfront
    cache_keys = %i[cache_paths cache_viewer_paths cache_include_cookies cache_exclude_cookies]
    unless edge.is_a?(Hash) && [true, false].include?(edge[:enabled]) &&
        (edge.keys - cache_keys - %i[enabled domain certificate_arn hosted_zone_id external_aliases]).empty?
      raise Jets::Error, "Check config.cloudfront settings and set enabled to true or false."
    end
    cache_keys.each do |key|
      next unless edge.key?(key)
      unless edge[key].is_a?(Array) && edge[key].all?(String)
        raise Jets::Error, "Set config.cloudfront.#{key} to an array of strings."
      end
    end
    if edge.key?(:external_aliases) && !(edge[:external_aliases].is_a?(Array) && edge[:external_aliases].all?(String))
      raise Jets::Error, "Set config.cloudfront.external_aliases to an array of hostnames."
    end
    if edge[:enabled]
      data[:web][:cloudfront] = edge.except(:enabled)
    elsif edge.except(:enabled).any?
      raise Jets::Error, "Set config.cloudfront.enabled to true before configuring CloudFront options."
    end
    layers = Jets.config.lambda.layers
    supplied = Jets.config.lambda.layer_gems || {}
    unless layers.is_a?(Array) && supplied.is_a?(Hash) && (supplied.values - layers).empty?
      raise Jets::Error, "Map each config.lambda.layer_gems entry to an ARN in config.lambda.layers"
    end
    data[:layers] = layers unless layers.empty?
    data[:layer_gems] = supplied unless supplied.empty?
    data
  end

  private

  def application_permissions
    config = Jets.config
    settings = {}
    statements = Permissions.statements(config.iam_policy, "config.iam_policy")
    unless config.default_iam_policy.nil?
      settings[:replace_default_iam_policy] = true
      statements += Permissions.statements(config.default_iam_policy, "config.default_iam_policy")
    end
    managed = Permissions.managed(config.managed_iam_policy, "config.managed_iam_policy")
    settings[:iam_policy] = statements.uniq if statements.any?
    settings[:managed_iam_policy] = managed if managed.any?
    settings
  end

  # Jets 5 accepted CloudFormation names and Ruby-style keys. Normalize
  # before JSON encoding so conflicting spellings cannot overwrite a list.
  def vpc_config(options, inherited = nil, source = "config.function")
    unless options.is_a?(Hash) && options.any?
      raise Jets::Error, "Set #{source}.vpc_config to a hash with subnet_ids and security_group_ids."
    end
    result = {}
    options.each do |key, ids|
      name = case key.to_s
      when "SubnetIds", "subnet_ids" then :subnet_ids
      when "SecurityGroupIds", "security_group_ids" then :security_group_ids
      else
        raise Jets::Error, "Only subnet_ids and security_group_ids are supported in #{source}.vpc_config."
      end
      raise Jets::Error, "Duplicate #{name} in #{source}.vpc_config." if result.key?(name)
      result[name] = ids
    end
    result = inherited.merge(result) if inherited
    %i[subnet_ids security_group_ids].each do |name|
      ids = result[name]
      unless ids.is_a?(Array) && ids.any? && ids.all? { |id| id.is_a?(String) }
        raise Jets::Error, "Set #{source}.vpc_config #{name} to a nonempty array of IDs."
      end
    end
    result
  end

  # Reject settings schema 1 cannot represent before Go reserves a deploy.
  def validate_configuration!
    config = Jets.config
    config.prewarm.validate!
    packages = [config.package_type, config.function.package_type].compact
    if packages.any? { |type| type.to_s.downcase != "zip" } || config.function.image_uri
      raise Jets::Error, "Jets 7 supports ZIP packages only. Use Jetway for container images."
    end
    runtime = Jets.lambda_runtime(config.function.runtime)
    if runtime != Jets.ruby_runtime
      raise Jets::Error, "Your bundle uses #{Jets.ruby_runtime} but this app targets #{runtime}. Select Ruby #{runtime.delete_prefix("ruby")} and run bundle install, or update config.function.runtime."
    end
    if Array(config.function.architectures || "x86_64") != ["x86_64"]
      raise Jets::Error, "Jets precompiled gems require x86_64. Set config.function.architectures to [\"x86_64\"] or remove the override."
    end
    @app_vpc = config.function.key?(:vpc_config) ? vpc_config(config.function.vpc_config) : nil
    settings = config.function.except(:runtime, :architectures, :package_type, :vpc_config)
    if settings[:cors] == false
      settings.delete(:cors)
      warn "Jets 7 ignores config.function.cors = false. You can remove this setting."
    end
    @function_settings = function_settings(settings, "config.function")
    check_runtime!(@function_settings, "config.function")
    # Keep default apps compatible with earlier schema 1 readers.
    defaults = function_settings(config.function_defaults, "config.function")
    @function_settings.delete_if { |key, value| defaults[key] == value }
    unless config.environment.empty?
      raise Jets::Error, "Jets 7 cannot deploy config.environment. Verify your app's configuration before migrating."
    end
    if config.pro.disable || config.gems.disable
      raise Jets::Error, "Jets 7 ZIP builds require the Jets gem service. Remove the disable setting."
    end
    if config.build.prebundle_copy.present?
      warn "Jets 7 ignores config.build.prebundle_copy. Check that the files your Gemfile reads are available before bundling."
    end
    if config.deploy.stagger.enabled
      warn "Jets 7 ignores config.deploy.stagger.enabled. Remove it because all resources deploy in one stack."
    end
    @resource_tags = stack_tags(config)
    if config.api.s3_cors_configuration
      raise Jets::Error, "Remove config.api.s3_cors_configuration. Set CORS on the bucket serving your assets. Jets 7 uses a private bucket for deployment packages."
    end
    if config.api != config.api_defaults ||
        config.api_mode || config.lambda.url || config.lambda.apigw ||
        config.domain.name || Jets.custom_domain?
      raise Jets::Error, "Jets 7 uses a single Lambda Function URL. Remove API Gateway configuration."
    end
    @s3_filters = Jets::S3Filters.for_app(config)
  end

  # Jets 5 passes these to CreateStack and UpdateStack. Keep the controller
  # layout and routing settings fixed to the single Jets 7 web function.
  def stack_tags(config)
    cfn = config.cfn.deep_dup
    build = cfn[:build] if cfn.is_a?(Hash)
    tags = build.delete(:resource_tags) if build.is_a?(Hash)
    defaults = config.cfn_defaults.deep_dup
    defaults.build.delete(:resource_tags)
    if build.is_a?(Hash)
      if build.key?(:controllers) && build[:controllers] != defaults.build.controllers
        raise Jets::Error, "Jets 7 runs all controllers in one Lambda. Review execution roles and function settings before removing config.cfn.build.controllers."
      end
      if build[:routes] == "one_apigw_method_for_all_routes"
        warn "Jets 7 ignores config.cfn.build.routes. Test routing through the Lambda Function URL."
        build[:routes] = defaults.build.routes
      elsif build[:routes]
        raise Jets::Error, "Remove config.cfn.build.routes. Jets 7 routes HTTP requests through a Lambda Function URL instead of API Gateway."
      end
    end
    unless cfn == defaults
      raise Jets::Error, "Jets 7 cannot deploy custom config.cfn settings other than config.cfn.build.resource_tags."
    end
    unless tags.is_a?(Hash)
      raise Jets::Error, "Set config.cfn.build.resource_tags to a hash."
    end
    tags.each_with_object({}) do |(key, value), result|
      valid_key = key.is_a?(String) || key.is_a?(Symbol)
      unless valid_key && value.is_a?(String) && !result.key?(key.to_s)
        raise Jets::Error, "Use distinct keys and string values in config.cfn.build.resource_tags."
      end
      result[key.to_s] = value
    end
  end

  # Only ApplicationController can set class-wide options on the single
  # web Lambda. Reject action and subclass settings instead of widening them.
  def controller_settings!(web, klass)
    return unless klass.is_a?(Class) && klass < Jets::Controller::Base

    properties = klass.ancestors.filter_map do |ancestor|
      next unless ancestor.respond_to?(:class_properties)
      next if ancestor.name == "ApplicationController" && web[:enabled]

      ancestor.class_properties
    end
    properties.concat(klass.definitions.map(&:properties))
    if (key = properties.find(&:any?)&.keys&.first)
      raise Jets::Error, "Jets 7 uses one web function. Cannot deploy #{key} on #{klass.name}."
    end
    if klass.name == "ApplicationController" && web[:enabled]
      web.merge!(function_settings(klass.class_properties, klass.name, web))
      check_runtime!(web, klass.name)
    end
  end

  # Keep the spelling of user variables, including lowercase names.
  # Only explicitly selected values cross the private CLI handoff.
  def function_environment(values, source, allow_refs)
    if values.is_a?(Hash) && values.size == 1 && %w[variables Variables].include?(values.keys.first.to_s) && values.values.first.is_a?(Hash)
      values = values.values.first
    end
    unless values.is_a?(Hash)
      raise Jets::Error, "Set #{source}.environment to a hash of Lambda environment variables."
    end

    values.each_with_object({}) do |(key, value), result|
      name = key.to_s
      valid_key = key.is_a?(String) || key.is_a?(Symbol)
      unless valid_key && name.match?(/\A[a-zA-Z][a-zA-Z0-9_]+\z/)
        raise Jets::Error, "Invalid Lambda environment variable name in #{source}."
      end
      raise Jets::Error, "Duplicate environment variable #{name} in #{source}." if result.key?(name)
      reference = allow_refs && value.is_a?(Hash) && value.size == 1 && %w[Ref Fn::GetAtt Fn::Sub].include?(value.keys.first.to_s)
      raise Jets::Error, "Set #{name} in #{source} to a string." unless value.is_a?(String) || reference

      result[name] = value
    end
  end

  # Class properties use Ruby keys. Method properties have already passed
  # through the CloudFormation camelizer. Normalize each level before merging.
  def function_settings(properties, source, inherited = {}, kind: nil)
    properties.each_with_object({}) do |(key, value), result|
      name, setting = function_setting(key, value, source, inherited, kind)
      raise Jets::Error, "Duplicate #{source}.#{key}." if result.key?(name)

      result[name] = setting
    end
  end

  def function_setting(key, value, source, inherited, kind)
    label = "#{source}.#{key}"
    case key.to_s.underscore
    when "runtime"
      [:runtime, value]
    when "handler"
      raise Jets::Error, "Remove #{label}. Jets generates the web handler." unless kind == :job
      unless value.is_a?(String) || value.is_a?(Symbol)
        raise Jets::Error, "Set #{label} to a public job method."
      end
      [:handler, value.to_s]
    when "function_name"
      raise Jets::Error, "Remove #{label}. Jets generates function names from the stack and function."
    when "dead_letter_config"
      [:dead_letter_arn, setting_string(single_property(value, "target_arn", label), label)]
    when "tracing_config"
      [:tracing_mode, setting_string(single_property(value, "mode", label), label)]
    when "kms_key_arn"
      [:kms_key_arn, setting_string(value, label)]
    when "tags"
      [:tags, function_tags(value, source)]
    when "iam_policy", "managed_iam_policy"
      raise Jets::Error, "Use config.#{key} for application permissions." if source == "config.function"
      name = key.to_s.underscore.to_sym
      entries = (name == :iam_policy) ? Permissions.statements(value, source) : Permissions.managed(value, source)
      [name, inherited.fetch(name, []) | entries]
    when "role"
      unless value.is_a?(String) && value.start_with?("arn:")
        raise Jets::Error, "Set #{label} to the ARN of an existing IAM role."
      end
      [:role, value]
    when "environment"
      [:environment, inherited.fetch(:environment, {}).merge(function_environment(value, source, kind == :job || kind == :shared))]
    when "vpc_config"
      [:vpc_config, vpc_config(value, inherited[:vpc_config] || @app_vpc, source)]
    when "description"
      raise Jets::Error, "Set #{label} to a string." unless value.is_a?(String)
      [:description, value]
    when "memory_size"
      [:memory_mb, setting_integer(value, 128..10240, label)]
    when "timeout"
      [:timeout_seconds, setting_integer(value, 1..900, label)]
    when "ephemeral_storage"
      [:storage_mb, setting_integer(single_property(value, "size", label), 512..10240, label)]
    when "reserved_concurrent_executions"
      [:reserved_concurrency, setting_integer(value, 0.., label)]
    else
      setting = (source == "config.function") ? label : "#{key} on #{source}"
      raise Jets::Error, "Jets 7 cannot deploy #{setting}."
    end
  end

  # Resolve class and method overrides before checking the final runtime.
  # All functions use the same Ruby bundle and native gem layer.
  def check_runtime!(settings, source)
    return unless settings.key?(:runtime)

    runtime = settings.delete(:runtime)
    return if [Jets.ruby_runtime, "ruby"].include?(runtime.to_s)

    raise Jets::Error, "Set runtime on #{source} to #{Jets.ruby_runtime} or remove the override. All functions share one Ruby bundle."
  end

  def single_property(value, key, label)
    unless value.is_a?(Hash) && value.size == 1 && value.keys.first.to_s.underscore == key
      raise Jets::Error, "Set #{label} to a hash with #{key}."
    end
    value.values.first
  end

  def setting_string(value, label)
    raise Jets::Error, "Set #{label} to a nonempty string." unless value.is_a?(String) && !value.empty?
    value
  end

  def setting_integer(value, range, label)
    unless value.is_a?(Integer) && range.cover?(value)
      raise Jets::Error, "Set #{label} to an integer in #{range}."
    end
    value
  end

  def function_tags(tags, source)
    raise Jets::Error, "Set #{source}.tags to an array of key and value pairs." unless tags.is_a?(Array)

    tags.map do |tag|
      pair = tag.is_a?(Hash) && tag.transform_keys { |key| key.to_s.downcase }
      unless pair && tag.size == 2 && pair.keys.sort == %w[key value] && pair.values.all?(String)
        raise Jets::Error, "Set each tag on #{source} to a string key and value."
      end
      pair
    end
  end

  def separate_environment_refs!(settings)
    # Separate public CloudFormation expressions only after overrides have
    # been merged. Literal strings always travel through the masked path.
    references = settings.fetch(:environment, {}).select { |_, value| value.is_a?(Hash) }
    if references.any?
      settings[:environment_refs] = references
      settings[:environment] = settings[:environment].except(*references.keys)
    end
  end

  def shared_groups
    Dir.glob("app/shared/resources/*.rb", base: Jets.root).map do |path|
      klass = Jets::Klass.from_path(path)
      unless klass.is_a?(Class) && klass < Jets::Stack && klass.declared?
        raise Jets::Error, "Expected a Jets::Stack with shared resources or outputs in #{path}"
      end
      klass
    end
  end

  def shared_functions(groups)
    paths = Dir.glob("app/shared/functions/*.rb", base: Jets.root)
    used = []
    # Jets 5 passes only explicitly declared variables to shared handlers.
    # Exclude app variables before merging so a partial override stays private.
    defaults = @function_settings.except(:environment)
    functions = groups.flat_map do |group|
      group.functions.map do |path, options|
        source = "#{group.name}.#{path}"
        properties = options.dup
        shared_role = SimpleFunction.extract_role!(properties, source)
        function_name = SimpleFunction.extract_name!(properties, source)
        name, method = SimpleFunction.extract_handler!(properties, path)
        file = "app/shared/functions/#{name}.rb"
        raise Jets::Error, "Expected #{file} for #{source}" unless paths.include?(file)
        SimpleFunction.read(file, method)
        used << file
        overrides = function_settings(properties, source, defaults, kind: :shared)
        separate_environment_refs!(overrides)
        check_runtime!(overrides, source)
        overrides[:handler_file] = name unless name == path
        overrides[:handler] = method unless method == "lambda_handler"
        overrides[:function_name] = function_name if function_name
        overrides[:shared_role] = shared_role if shared_role
        defaults.merge(overrides).merge(path: path, group: group.name)
      end
    end
    if (unused = (paths - used).first)
      raise Jets::Error, "Declare #{unused} with function in a shared resource group"
    end
    functions
  end

  def jobs
    files = Dir.glob("app/jobs/**/*.rb", base: Jets.root)
    files.reject! { |path| path.start_with?("app/jobs/concerns/") || File.basename(path) == "application_job.rb" }
    files.flat_map do |path|
      klass = Jets::Klass.from_path(path)
      klass.definitions.map do |definition|
        job(klass, definition)
      end
    end.sort_by { |item| [item[:class], item[:method]] }
  end

  def job(klass, definition)
    settings = @function_settings.dup
    klass.ancestors.reverse_each do |ancestor|
      next unless ancestor.respond_to?(:class_properties)

      settings.merge!(function_settings(ancestor.class_properties, ancestor.name, settings, kind: :job))
    end
    source = "#{klass.name}##{definition.meth}"
    settings.merge!(function_settings(definition.properties, source, settings, kind: :job))
    check_runtime!(settings, source)
    if (handler = settings[:handler])
      unless klass.lambda_functions.include?(handler.to_sym)
        raise Jets::Error, "Set handler on #{source} to a public job method defined on #{klass.name}."
      end
      settings.delete(:handler) if handler == definition.meth.to_s
    end
    separate_environment_refs!(settings)
    settings[:resources] = definition.resources if definition.resources.any?
    # A job can require creation order without reading a shared output.
    klass.shared_dependencies.each do |stack, prefixed|
      key = prefixed ? :prefixed_dependencies : :depends_on
      (settings[key] ||= []) << stack.name
    end
    {
      class: klass.name,
      method: definition.meth.to_s,
      **settings,
      events: definition.events.map { |event| apply_s3_filters(event) }
    }
  end

  def apply_s3_filters(event)
    return event unless event[:type] == "s3_object_created"
    if @s3_filters && event.key?(:s3_filters)
      raise Jets::Error, "Choose S3 filters on the job or in notification_configuration, not both."
    end

    filters = @s3_filters || event[:s3_filters]
    return event.except(:s3_filters) if filters.nil? || filters == [{}]

    return event.merge(s3_filters: filters) unless filters.any? { |filter| filter.key?(:deletion_types) }

    # Never let an empty branch implicitly add every upload to a removal rule.
    branches = filters.map { |filter| filter.empty? ? {all_creations: true} : filter }
    event.merge(type: "s3_object_change", s3_filters: branches)
  end
end
