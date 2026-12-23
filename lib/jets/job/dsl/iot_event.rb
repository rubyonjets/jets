module Jets::Job::Dsl
  module IotEvent
    def iot_event(input, options = {})
      if input.is_a?(String)
        payload = event_options(:iot_event, options, %i[description aws_iot_sql_version rule_disabled enabled])
        payload[:sql] = input
      else
        raise Jets::Error, "Pass iot_event settings together on #{name}" unless options == {}
        payload = event_options(:iot_event, input, %i[topic_rule_payload sql description aws_iot_sql_version rule_disabled enabled])
        if payload.key?(:topic_rule_payload)
          raise Jets::Error, "Pass only topic_rule_payload on #{name}" unless payload.size == 1
          payload = event_options(:iot_event, payload[:topic_rule_payload], %i[sql description aws_iot_sql_version rule_disabled enabled])
        end
      end
      unless payload[:sql].is_a?(String) && !payload[:sql].strip.empty? &&
          payload.values_at(:sql, :description).compact.all? { |s| s.is_a?(String) && !s.include?("{{resolve:") }
        raise Jets::Error, "Expected literal SQL and an optional description for iot_event on #{name}"
      end
      if payload.key?(:aws_iot_sql_version) && !%w[2015-10-08 2016-03-23 beta].include?(payload[:aws_iot_sql_version])
        raise Jets::Error, "Invalid aws_iot_sql_version for iot_event on #{name}"
      end
      if payload.key?(:rule_disabled)
        disabled = payload.delete(:rule_disabled)
        if payload.key?(:enabled) || ![true, false, "true", "false"].include?(disabled)
          raise Jets::Error, "Use one boolean rule_disabled or enabled for iot_event on #{name}"
        end
        payload[:enabled] = disabled.to_s == "false"
      end
      record_event(payload.slice(:enabled), type: "iot", iot: payload.except(:enabled))
    end
  end
end
