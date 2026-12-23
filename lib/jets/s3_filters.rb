require "uri"

# Translate the Jets 5 notification configuration into match conditions.
# Jets 7 owns the rule, never the existing bucket or its notifications.
module Jets::S3Filters
  def self.for_app(config)
    current = fields(config.events.s3, :configure_bucket, :notification_configuration)
    legacy = fields(config.s3_event, :configure_bucket, :notification_configuration)
    unless current.empty? || legacy.empty?
      raise Jets::Error, "Choose one S3 configuration: config.events.s3 or config.s3_event."
    end
    settings = current.merge(legacy)
    if settings.key?(:configure_bucket) && settings[:configure_bucket] != false
      raise Jets::Error, "Remove Jets 5 S3 configure_bucket. Enable EventBridge on the bucket."
    end
    return if !settings.key?(:notification_configuration)
    if settings.key?(:configure_bucket)
      raise Jets::Error, "Remove configure_bucket: false before migrating inactive S3 notification filters."
    end

    notifications = fields(settings[:notification_configuration], :topic_configurations)
    topics = notifications[:topic_configurations]
    unless topics.is_a?(Array) && topics.any?
      raise Jets::Error, "Expected S3 topic_configurations with an ObjectCreated or ObjectRemoved event."
    end
    filters = topics.flat_map do |topic|
      entry = fields(topic, :events, :topic_arn, :filter)
      unless entry[:topic_arn] == "!Ref SnsTopic"
        raise Jets::Error, "Only the Jets 5 !Ref SnsTopic notification can move to an S3 EventBridge rule."
      end
      options = entry.key?(:filter) ? key_filters(entry[:filter]) : {}
      build(options.merge(events: entry[:events]))
    end
    if filters.any?(&:empty?) && filters.count { |entry| !entry.key?(:deletion_types) } > 1
      raise Jets::Error, "An unfiltered S3 ObjectCreated topic would match every upload. Remove overlapping topics."
    end
    filters
  end

  def self.build(options)
    filter = options.slice(:prefix, :suffix)
    filter.each do |name, value|
      unless value.is_a?(String) && value.valid_encoding? && value.bytesize.between?(1, 1024) &&
          !value.match?(/[[:cntrl:]*]|\{\{resolve:/)
        raise Jets::Error, "Expected a literal S3 #{name} of 1 to 1024 bytes without wildcards."
      end
    end
    events = options.fetch(:events, ["s3:ObjectCreated:*"])

    unless events.is_a?(Array) && events.any?
      raise Jets::Error, "Expected a nonempty array of S3 events."
    end

    # Keep creations and removals separate even when they share a key filter.
    events.uniq.group_by { |event| event.to_s.split(":")[1] }.map do |kind, names|
      case kind
      when "ObjectCreated"
        next filter if names == ["s3:ObjectCreated:*"]

        filter.merge(reasons: operations(names, kind, Jets::Job::Helpers::S3Event::CREATED))
      when "ObjectRemoved"
        removed = Jets::Job::Helpers::S3Event::REMOVED
        types = (names == ["s3:ObjectRemoved:*"]) ? removed.keys : operations(names, kind, removed)
        filter.merge(deletion_types: types)
      else
        raise Jets::Error, "Use S3 ObjectCreated or ObjectRemoved events."
      end
    end
  end

  def self.operations(names, kind, mapping)
    names.map do |name|
      match = mapping.find { |_, suffix| name == "s3:#{kind}:#{suffix}" }
      raise Jets::Error, "Use s3:#{kind}:* alone or select from #{mapping.values.join(", ")}." unless match

      match.first
    end
  end

  def self.key_filters(filter)
    key = fields(filter, :key)
    rules = fields(key[:key], :filter_rules)[:filter_rules]
    unless rules.is_a?(Array) && rules.any?
      raise Jets::Error, "Expected S3 key filter_rules with a prefix or suffix."
    end
    rules.each_with_object({}) do |rule, result|
      entry = fields(rule, :name, :value)
      name, value = entry.values_at(:name, :value)
      unless %w[prefix suffix].include?(name) && !result.key?(name.to_sym) && value.is_a?(String)
        raise Jets::Error, "Expected one S3 prefix or suffix per filter name."
      end
      # S3 notification filters use form encoding. EventBridge matches the key.
      result[name.to_sym] = URI.decode_www_form_component(value)
    rescue ArgumentError
      raise Jets::Error, "Invalid URL encoding in S3 filter."
    end
  end

  def self.fields(input, *allowed)
    raise Jets::Error, "Expected an S3 configuration hash." unless input.is_a?(Hash)

    input.each_with_object({}) do |(key, value), result|
      field = key.to_s.underscore.to_sym
      unless allowed.include?(field) && !result.key?(field)
        raise Jets::Error, "Unsupported or duplicate S3 option #{key}."
      end
      result[field] = value
    end
  end
  private_class_method :fields, :key_filters, :operations
end
