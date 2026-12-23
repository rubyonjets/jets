module Jets::Job::Dsl
  # The Go CLI resolves queue names in the deployment account. Loading a
  # job in a test or a Lambda process never needs to look up that account.
  module SqsEvent
    def sqs_event(queue, options = {})
      queue_event(queue, options, manual: false)
    end

    private

    def queue_event(queue, options, manual:)
      queue = shared_reference(queue) if queue.is_a?(Hash) && queue.keys == ["Ref"]
      reference = case queue
      when Jets::Stack::Reference
        raise Jets::Error, "Expected a shared SQS queue on #{name}" unless queue.type == :sqs
        {mode: "shared", name: queue.id}
      when :generate_queue, "generate_queue"
        {mode: "create"}
      when /\Aarn:aws[a-z-]*:sqs:[\w-]+:\d{12}:[\w-]+(?:\.fifo)?\z/
        {mode: "existing", arn: queue}
      when /\A[\w-]+(?:\.fifo)?\z/
        {mode: "existing", name: queue}
      else
        raise Jets::Error, "Unsupported SQS queue on #{name} in app definition v1"
      end
      settings = mapping_options("sqs_event", options, %i[queue_properties scaling_config])
      if settings.key?(:scaling_config)
        scaling = event_options("sqs_event scaling_config", settings[:scaling_config], [:maximum_concurrency])
        unless scaling.key?(:maximum_concurrency)
          raise Jets::Error, "Set maximum_concurrency in scaling_config for sqs_event on #{name}"
        end
        check_event_numbers("sqs_event scaling_config", scaling, maximum_concurrency: 2..1000)
        settings[:scaling_config] = scaling
      end
      window = settings.fetch(:maximum_batching_window_in_seconds, 0)
      large = settings.fetch(:batch_size, 10) > 10
      if queue.to_s.end_with?(".fifo") && (large || settings.key?(:maximum_batching_window_in_seconds))
        raise Jets::Error, "Use a batch_size of at most 10 and omit the batching window for FIFO on #{name}"
      end
      if large && window.zero?
        raise Jets::Error, "Set maximum_batching_window_in_seconds to at least 1 for batch_size above 10 on #{name}"
      end

      if settings.key?(:queue_properties)
        unless reference[:mode] == "create"
          raise Jets::Error, "Use queue_properties only with :generate_queue on #{name}"
        end
        settings[:queue_properties] = Jets::QueueProperties.parse(settings[:queue_properties], name)
      end
      record_mapping("sqs", :queue, reference, settings, manual: manual)
    end
  end
end
