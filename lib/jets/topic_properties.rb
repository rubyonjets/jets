# Shared and job-owned standard topics accept the same settings.
module Jets::TopicProperties
  def self.parse(properties, source)
    unless properties.is_a?(Hash)
      raise Jets::Error, "Expected SNS topic_properties with display_name or kms_master_key_id on #{source}"
    end

    properties.each_with_object({}) do |(key, value), result|
      name = key.to_s.underscore.to_sym
      unless %i[display_name kms_master_key_id].include?(name) && !result.key?(name)
        raise Jets::Error, "Use display_name or kms_master_key_id once each for SNS topic_properties on #{source}"
      end
      limit = (name == :display_name) ? 100 : 2048
      unless value.is_a?(String) && value.present? && value.length <= limit && !value.include?("{{resolve:")
        raise Jets::Error, "Use #{name} with 1 to #{limit} literal characters for SNS topic_properties on #{source}"
      end
      result[name] = value
    end
  end
end
