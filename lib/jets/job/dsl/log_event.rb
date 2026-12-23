module Jets::Job::Dsl
  module LogEvent
    def log_event(group, options = {})
      settings = event_options(:log_event, options, [:filter_pattern])
      pattern = settings.fetch(:filter_pattern, "")
      unless group.is_a?(String) && group.match?(%r{\A[.\-_/#A-Za-z0-9]{1,512}\z}) && !group.start_with?("aws/")
        raise Jets::Error, "Expected an existing CloudWatch log group for log_event on #{name}"
      end
      unless pattern.is_a?(String) && pattern.size <= 1024 && !pattern.include?("{{resolve:")
        raise Jets::Error, "Expected a literal filter_pattern for log_event on #{name}"
      end
      record_event({}, type: "log", log: {group: group, filter_pattern: pattern})
    end
  end
end
