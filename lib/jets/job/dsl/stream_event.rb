module Jets::Job::Dsl
  module StreamEvent
    def dynamodb_event(table, options = {})
      unless table.is_a?(String) && !table.empty?
        raise Jets::Error, "Expected a table name or stream ARN for dynamodb_event on #{name}"
      end
      unless table.start_with?("arn:")
        config = Jets.config.events.dynamodb
        prefix = config.table_namespace
        namespace = case prefix
        when true then Jets.table_namespace
        when false, nil then nil
        when String then prefix
        else raise Jets::Error, "Expected a boolean or string for config.events.dynamodb.table_namespace"
        end
        table = [namespace, table].compact.join(config.table_namespace_separator)
      end
      stream_event("dynamodb", table, options, "TRIM_HORIZON")
    end

    def kinesis_event(stream, options = {})
      stream_event("kinesis", stream, options, "LATEST")
    end

    private

    # Stream discovery belongs to the deployer. Never call AWS while
    # loading jobs in the console, test suite, template build or Lambda.
    def stream_event(type, source, options, default, manual: false)
      settings = mapping_options("#{type}_event", options, EventSourceMapping::STREAM)
      settings[:starting_position] = settings.fetch(:starting_position, default)
      position = settings[:starting_position]
      timestamp = settings[:starting_position_timestamp]
      valid_position = if position == "AT_TIMESTAMP"
        type == "kinesis" && (timestamp.is_a?(Integer) || timestamp.is_a?(Float)) && timestamp.finite? && timestamp >= 0
      else
        %w[LATEST TRIM_HORIZON].include?(position) && !settings.key?(:starting_position_timestamp)
      end
      unless valid_position
        raise Jets::Error, "Invalid starting position or timestamp for #{type}_event on #{name}"
      end
      check_event_numbers("#{type}_event", settings, maximum_retry_attempts: -1..10_000, parallelization_factor: 1..10)
      age = settings.fetch(:maximum_record_age_in_seconds, -1)
      if !age.is_a?(Integer) || (age != -1 && !age.between?(60, 604_800))
        raise Jets::Error, "Set maximum_record_age_in_seconds to -1 or 60..604800 for #{type}_event on #{name}"
      end
      unless [true, false].include?(settings.fetch(:bisect_batch_on_function_error, false))
        raise Jets::Error, "Use true or false for bisect_batch_on_function_error for #{type}_event on #{name}"
      end
      unless source.is_a?(String) && !source.empty?
        raise Jets::Error, "Expected a name or stream ARN for #{type}_event on #{name}"
      end
      reference = source.start_with?("arn:") ? {arn: source} : {name: source}
      record_mapping(type, :stream, reference, settings, manual: manual)
    end
  end
end
