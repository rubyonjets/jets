module Jets::Job::Dsl
  module RuleEvent
    def rate(expression, options = {})
      validate_schedule(expression)
      record_rule(options, type: "rate", every: expression)
    end

    def cron(expression, options = {})
      validate_schedule(expression)
      record_rule(options, type: "cron", expression: expression)
    end

    def schedule_job(expression, options = {})
      record_rule(options, schedule_fields(expression))
    end

    # Match events on the default EventBridge bus. Keep literal keys
    # intact so fields such as "instance-id" reach EventBridge unchanged.
    def rule_event(options = {})
      fields = %i[source detail_type detail resources id time version]
      options = event_options(:rule_event, options, fields + %i[event_pattern schedule_expression enabled state description])
      settings = options.extract!(:enabled, :state, :description)
      schedule = options.key?(:schedule_expression) ? schedule_fields(options.delete(:schedule_expression)) : nil
      return record_rule(settings, schedule) if schedule && options.empty?

      if options.key?(:event_pattern)
        unless options.size == 1
          raise Jets::Error, "Pass only pattern fields inside rule_event event_pattern on #{name}"
        end
        options = event_options(:rule_event, options[:event_pattern], fields)
      end

      if options.empty?
        raise Jets::Error, "Expected a nonempty rule_event pattern such as source, detail_type or detail on #{name}"
      end
      pattern = options.each_with_object({}) do |(field, values), result|
        key = field.to_s.tr("_", "-")
        result[key] = (field == :detail) ? rule_detail(values) : rule_values(values, key)
      end
      event = {type: "rule", pattern: pattern}
      event.merge!(schedule.except(:type)) if schedule
      record_rule(settings, event)
    end

    private

    def schedule_fields(expression)
      case expression
      when /\Arate\((.+)\)\z/ then {type: "rate", every: $1}
      when /\Acron\((.+)\)\z/ then {type: "cron", expression: $1}
      else
        raise Jets::Error, "Expected rate(...) or cron(...) for schedule_job on #{name}"
      end
    end

    def record_rule(options, event)
      trigger = (event[:type] == "rule") ? "rule_event" : event[:type]
      options = event_options(trigger, options, %i[description enabled state])
      if options.key?(:state)
        if options.key?(:enabled) || !%w[ENABLED DISABLED].include?(options[:state])
          raise Jets::Error, "Use State: 'ENABLED' or 'DISABLED' or the enabled flag alone for #{trigger} on #{name}"
        end
        options[:enabled] = options.delete(:state) == "ENABLED"
      end
      if options.key?(:description)
        description = options[:description]
        unless description.is_a?(String) && description.length.between?(1, 512) && !description.include?("{{resolve:")
          raise Jets::Error, "Expected a description of 1 to 512 characters for #{trigger} on #{name}"
        end
        event[:description] = description
      end
      record_event(options.slice(:enabled), event)
    end

    def rule_values(values, key)
      unless values.is_a?(Array) && values.any?
        raise Jets::Error, "Expected a nonempty array of matches for #{key} in rule_event on #{name}"
      end
      values.map do |value|
        next value if rule_string?(value)
        if value.is_a?(Hash) && value.size == 1
          operator, operand = value.first
          operator = operator.to_s.tr("_", "-") if operator.is_a?(Symbol)
          if operand.is_a?(Hash) && operand.size == 1
            nested, match = operand.first
            nested = nested.to_s.tr("_", "-") if nested.is_a?(Symbol)
            if nested_rule_comparison?(operator, nested, match)
              next({operator => {nested => match}})
            end
          elsif rule_comparison?(operator, operand)
            next({operator => operand})
          end
        end
        raise Jets::Error, "Invalid match for #{key} in rule_event on #{name}"
      end
    end

    def rule_string?(value)
      value.is_a?(String) && !value.strip.empty? && !value.include?("{{resolve:")
    end

    def nested_rule_comparison?(operator, nested, match)
      case operator
      when "prefix", "suffix"
        nested == "equals-ignore-case" && rule_string?(match)
      when "anything-but"
        %w[prefix suffix equals-ignore-case].include?(nested) && rule_strings?(match)
      end
    end

    def rule_strings?(operand)
      rule_string?(operand) || (operand.is_a?(Array) && operand.any? && operand.all? { |item| rule_string?(item) })
    end

    def rule_comparison?(operator, operand)
      case operator
      when "prefix", "suffix", "equals-ignore-case"
        rule_string?(operand)
      when "anything-but"
        rule_strings?(operand)
      when "exists"
        operand == true || operand == false
      end
    end

    def rule_detail(detail)
      unless detail.is_a?(Hash) && !detail.empty?
        raise Jets::Error, "Expected a nonempty detail hash for rule_event on #{name}"
      end
      detail.each_with_object({}) do |(key, value), fields|
        key = key.to_s.gsub(/_([a-z])/) { $1.upcase } if key.is_a?(Symbol)
        unless key.is_a?(String) && key.match?(/\A[a-zA-Z0-9_-]+\z/) && !fields.key?(key) && !%w[Ref Condition].include?(key)
          raise Jets::Error, "Invalid or duplicate detail field for rule_event on #{name}"
        end
        fields[key] = value.is_a?(Hash) ? rule_detail(value) : rule_values(value, key)
      end
    end

    def validate_schedule(expression)
      unless expression.is_a?(String) && !expression.empty?
        raise Jets::Error, "Expected a schedule string on #{name} in app definition v1"
      end
    end
  end
end
