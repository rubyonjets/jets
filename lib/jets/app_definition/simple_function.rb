require "ripper"

# Inspect the standalone Lambda entry point without executing its top-level
# code at build time. Jets 5 copies this file directly into handlers/functions.
class Jets::AppDefinition::SimpleFunction
  # Unlike job names, Jets 5 allowed shared functions to override the
  # physical Lambda name. Keep the declaration key for references.
  def self.extract_name!(properties, source)
    keys = properties.keys.select { |key| key.to_s.underscore == "function_name" }
    return if keys.empty?
    raise Jets::Error, "Duplicate function name for #{source}." unless keys.one?

    name = properties.delete(keys.first)
    unless name.is_a?(String) && name.match?(/\A[a-zA-Z0-9_-]{1,64}\z/)
      raise Jets::Error, "Set FunctionName on #{source} to 1–64 letters, digits, underscores or hyphens."
    end
    name
  end

  # A role Ref returns its name. Lambda needs the Arn attribute instead.
  def self.extract_role!(properties, source)
    keys = properties.keys.select { |key| key.to_s.underscore == "role" }
    return if keys.empty?
    raise Jets::Error, "Duplicate role for #{source}." unless keys.one?

    value = properties[keys.first]
    return unless value.is_a?(Hash)

    parts = value["Fn::GetAtt"]
    unless value.size == 1 && parts.is_a?(Array) && parts.size == 2 &&
        parts.first.is_a?(String) && parts.first.match?(/\A[A-Z][A-Za-z0-9]*\z/) && parts.last == "Arn"
      raise Jets::Error, "Use get_att(:role_name, :arn) for the IAM role on #{source}."
    end
    properties.delete(keys.first)
    parts.first
  end

  # A shared function's declaration names the Lambda. Handler selects
  # the Ruby file and method independently of that name.
  def self.extract_handler!(properties, path)
    keys = properties.keys.select { |key| key.to_s.underscore == "handler" }
    return [path, "lambda_handler"] if keys.empty?
    raise Jets::Error, "Duplicate handler for #{path}." unless keys.one?

    entry = properties.delete(keys.first)
    unless entry.is_a?(String) && entry.match?(/\A[a-z][a-z0-9]*(_[a-z][a-z0-9]*)*\.[a-z][a-zA-Z0-9]*(_[a-zA-Z0-9]+)*\z/)
      raise Jets::Error, "Set Handler for #{path} to file_name.method_name from app/shared/functions."
    end
    entry.split(".")
  end

  def self.read(file, handler = "lambda_handler")
    name = file.sub(%r{\Aapp/(shared/)?functions/}, "").delete_suffix(".rb")
    unless name.match?(%r{\A[a-z][a-z0-9]*(?:[_/][a-z][a-z0-9]*)*\z})
      raise Jets::Error, "Use a snake_case Ruby file name for #{file}"
    end

    tree = Ripper.sexp(Jets.root.join(file).read)
    methods = tree&.last&.select { |node| node.first == :def && node[1][1] == handler }
    params = methods&.first&.at(2)
    params = params[1] if params&.first == :paren
    unless methods&.one? && params&.first == :params && params[1..4].compact.empty? &&
        params[5]&.map { |pair| pair[0][1] }&.sort == %w[context: event:]
      raise Jets::Error, "Define def #{handler}(event:, context:) in #{file}"
    end
    name
  end
end
