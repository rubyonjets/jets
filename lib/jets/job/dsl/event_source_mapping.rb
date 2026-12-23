module Jets::Job::Dsl
  module EventSourceMapping
    COMMON = %i[batch_size maximum_batching_window_in_seconds enabled function_response_types].freeze
    STREAM = %i[starting_position starting_position_timestamp maximum_record_age_in_seconds
      maximum_retry_attempts bisect_batch_on_function_error parallelization_factor].freeze

    # The low-level Jets 5 form supplies its own source ARN and IAM policy.
    # Route it through the same validators as the typed event helpers.
    def event_source_mapping(options = {})
      settings = event_options("event_source_mapping", options, COMMON + STREAM + %i[event_source_arn scaling_config])
      arn = settings.delete(:event_source_arn)
      service = arn.split(":", 4)[2] if arn.is_a?(String) && arn.start_with?("arn:")
      case service
      when "sqs"
        queue_event(arn, settings, manual: true)
      when "dynamodb", "kinesis"
        unless settings.key?(:starting_position)
          raise Jets::Error, "Set starting_position for a stream event_source_mapping on #{name}"
        end
        stream_event(service, arn, settings, nil, manual: true)
      else
        raise Jets::Error, "Use an SQS, DynamoDB Streams or Kinesis event_source_arn for event_source_mapping on #{name}"
      end
    end

    private

    def mapping_options(trigger, options, allowed)
      settings = event_options(trigger, options, COMMON + [:iam_policy] + allowed)
      check_event_numbers(trigger, settings, batch_size: 1..10_000, maximum_batching_window_in_seconds: 0..300)
      if settings.key?(:function_response_types) && ![[], ["ReportBatchItemFailures"]].include?(settings[:function_response_types])
        raise Jets::Error, "Use function_response_types: ['ReportBatchItemFailures'] or [] for #{trigger} on #{name}"
      end
      settings
    end

    # Mapping permissions belong to the next function's role. Keep them
    # out of the source properties and preserve other method policies.
    def record_mapping(type, key, reference, settings, manual:)
      policy = settings[:iam_policy]
      if settings.key?(:iam_policy) && (policy.blank? || Array.wrap(policy).flatten.empty?)
        raise Jets::Error, "Unsupported empty iam_policy for #{type}_event on #{name}"
      end
      source = reference.merge(settings.except(:enabled, :iam_policy))
      event = {:type => type, key => source}
      event[:manual_permissions] = true if manual
      record_event(settings.slice(:enabled), event)
      iam_policy(policy) if policy
    end
  end
end
