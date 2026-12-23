# Generated queues and shared queues accept the same timing and encryption options.
module Jets::QueueProperties
  RANGES = {message_retention_period: 60..1_209_600, delay_seconds: 0..900,
            receive_message_wait_time_seconds: 0..20, visibility_timeout: 0..43_200,
            kms_data_key_reuse_period_seconds: 60..86_400}.freeze

  def self.parse(options, source)
    raise Jets::Error, "Expected a hash for queue_properties on #{source}" unless options.is_a?(Hash)

    settings = options.each_with_object({}) do |(key, value), result|
      name = key.to_s.underscore.to_sym
      range = RANGES[name]
      if (!range && name != :kms_master_key_id) || result.key?(name)
        raise Jets::Error, "Unsupported or duplicate #{key} for queue_properties on #{source}"
      end
      if name == :kms_master_key_id
        unless value.is_a?(String) && value.present? && value.length <= 2048 && !value.include?("{{resolve:")
          raise Jets::Error, "Expected a literal kms_master_key_id for queue_properties on #{source}"
        end
      elsif !value.is_a?(Integer) || !range.cover?(value)
        raise Jets::Error, "Invalid #{name} for queue_properties on #{source}. Expected an integer in #{range}"
      end
      result[name] = value
    end
    if settings.key?(:kms_data_key_reuse_period_seconds) && !settings.key?(:kms_master_key_id)
      raise Jets::Error, "Set kms_master_key_id with kms_data_key_reuse_period_seconds for queue_properties on #{source}"
    end
    settings
  end
end
