# Keep policy conditions and resource names out of the Lambda property
# camelizer. Only IAM statement field names use CloudFormation spelling.
class Jets::AppDefinition::Permissions
  FIELDS = %w[Action NotAction Effect Resource NotResource Condition Sid Version Statement].to_h do |name|
    [name.underscore, name]
  end.freeze

  def self.statements(value, source)
    Array.wrap(value).flatten.flat_map do |entry|
      if entry.is_a?(String)
        action = entry.include?(":") ? entry : "#{entry}:*"
        next [{"Effect" => "Allow", "Action" => [action], "Resource" => "*"}]
      end

      fields = normalize(entry, source)
      next [fields] unless fields.key?("Version") || fields.key?("Statement")

      list = Array.wrap(fields["Statement"])
      unless fields.size == 2 && fields["Version"] == "2012-10-17" && list.any?
        raise Jets::Error, "Expected IAM version 2012-10-17 and statements in #{source}."
      end
      list.map { |statement| normalize(statement, source) }
    end.uniq
  end

  def self.managed(value, source)
    names = Array.wrap(value).flatten.uniq
    unless names.all? { |name| name.is_a?(String) && !name.empty? }
      raise Jets::Error, "Expected managed IAM policy names or ARNs in #{source}."
    end
    names
  end

  def self.normalize(statement, source)
    unless statement.is_a?(Hash)
      raise Jets::Error, "Expected an IAM statement in #{source}."
    end
    statement.each_with_object({}) do |(key, value), result|
      name = FIELDS[key.to_s.underscore]
      raise Jets::Error, "Unknown or duplicate IAM field in #{source}." if !name || result.key?(name)

      result[name] = value
    end
  end
  private_class_method :normalize
end
