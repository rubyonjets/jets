module Jets::Job::Dsl
  module SnsEvent
    def sns_event(topic, options = {})
      topic = shared_reference(topic) if topic.is_a?(Hash) && topic.keys == ["Ref"]
      settings = event_options("sns_event", options, %i[filter_policy filter_policy_scope redrive_policy topic_properties batch_size])
      if settings.key?(:batch_size)
        raise Jets::Error, "sns_event does not support batch_size on #{name}. Use sqs_event for batched delivery."
      end

      reference = SnsEvent.topic_reference(topic)
      raise Jets::Error, "Expected a standard SNS topic name, ARN or :generate_topic on #{name}" unless reference

      if settings.key?(:topic_properties)
        unless reference[:mode] == "create"
          raise Jets::Error, "Use topic_properties only with sns_event :generate_topic on #{name}"
        end
        reference.merge!(Jets::TopicProperties.parse(settings[:topic_properties], name))
      end

      event = {type: "sns", topic: reference}
      if settings.key?(:redrive_policy)
        policy = event_options("redrive_policy", settings[:redrive_policy], %i[dead_letter_target_arn])
        arn = policy[:dead_letter_target_arn]
        unless arn.is_a?(String) && arn.match?(/\Aarn:aws(-cn|-us-gov)?:sqs:[a-z0-9-]+:[0-9]{12}:[a-zA-Z0-9_-]{1,80}\z/)
          raise Jets::Error, "Set redrive_policy dead_letter_target_arn to a standard SQS queue ARN on #{name}"
        end
        event[:redrive_queue_arn] = arn
      end
      scope = settings[:filter_policy_scope]
      if settings.key?(:filter_policy_scope)
        unless %w[MessageAttributes MessageBody].include?(scope)
          raise Jets::Error, "Use MessageAttributes or MessageBody for filter_policy_scope on #{name}"
        end
        event[:filter_policy_scope] = scope
      end
      if settings.key?(:filter_policy)
        event[:filter_policy] = sns_filter(settings[:filter_policy], body: scope == "MessageBody")
      end
      record_event({}, event)
    end

    def self.topic_reference(topic)
      if topic.is_a?(Jets::Stack::Reference)
        {mode: "shared", name: topic.id} if topic.type == :sns
      elsif topic == :generate_topic || topic == "generate_topic"
        {mode: "create"}
      elsif topic.is_a?(String) && topic.match?(/\Aarn:aws(?:-cn|-us-gov)?:sns:[a-z0-9-]+:\d{12}:[a-zA-Z0-9_-]{1,256}\z/)
        {mode: "existing", arn: topic}
      elsif topic.is_a?(String) && topic.match?(/\A[a-zA-Z0-9_-]{1,256}\z/)
        {mode: "existing", name: topic}
      end
    end

    private

    def sns_literal?(value)
      value.is_a?(String) && !value.empty? && !value.include?("{{resolve:")
    end

    def sns_match(value)
      return value if sns_literal?(value)
      if value.is_a?(Hash) && value.size == 1
        operator, operand = value.first
        operator = operator.to_s.tr("_", "-") if operator.is_a?(Symbol)
        case operator
        when "exists"
          return {operator => operand} if [true, false].include?(operand)
        when "prefix", "suffix", "equals-ignore-case"
          return {operator => operand} if sns_literal?(operand)
        when "anything-but"
          if operand.is_a?(Hash) && operand.size == 1
            key, text = operand.first
            key = key.to_s if key.is_a?(Symbol)
            return {operator => {key => text}} if %w[prefix suffix].include?(key) && sns_literal?(text)
          elsif sns_literal?(operand) || (operand.is_a?(Array) && operand.any? && operand.all? { |v| sns_literal?(v) })
            return {operator => operand}
          end
        end
      end
      raise Jets::Error, "Invalid match in SNS filter_policy on #{name}"
    end

    # SNS counts leaf keys across the policy. Each leaf contributes its
    # list length times its depth to the product of match combinations.
    def sns_filter(policy, body:, depth: 1, totals: {leaves: 0, combinations: 1})
      unless policy.is_a?(Hash) && policy.size.between?(1, 5) && depth <= 150
        raise Jets::Error, "Expected 1 to 5 fields in SNS filter_policy on #{name}"
      end

      policy.each_with_object({}) do |(key, value), result|
        key = key.to_s if key.is_a?(Symbol)
        unless key.is_a?(String) && key.match?(/\A[a-zA-Z0-9_-]{1,256}\z/) &&
            !result.key?(key) && !%w[Ref Condition].include?(key)
          raise Jets::Error, "Use distinct field names for SNS filter_policy on #{name}"
        end
        if value.is_a?(Hash)
          raise Jets::Error, "Nested filter_policy fields require MessageBody on #{name}" unless body
          result[key] = sns_filter(value, body: true, depth: depth + 1, totals: totals)
          next
        end

        values = value.is_a?(String) ? [value] : value
        unless values.is_a?(Array) && values.any?
          raise Jets::Error, "Use a nonempty list of matches for SNS filter_policy on #{name}"
        end
        totals[:leaves] += 1
        totals[:combinations] *= depth * values.size
        raise Jets::Error, "SNS filter_policy exceeds 5 fields on #{name}" if totals[:leaves] > 5
        raise Jets::Error, "SNS filter_policy exceeds 150 combinations on #{name}" if totals[:combinations] > 150

        result[key] = values.map { |v| sns_match(v) }
      end
    end
  end
end
