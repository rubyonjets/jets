# The CLI resolves these references at deploy time. A runtime or local boot
# only registers the declaration and never needs the deployment files.
class Jets::SsmReferences
  def self.select(names)
    return {} unless Jets::AppDefinition.exporting?

    environment = Jets.env.to_s
    unless environment.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z/)
      raise Jets::Error, "Invalid environment name for Parameter Store references."
    end

    files = ["base", environment].uniq.map { |layer| "jets/env/#{layer}.ssm" }
    references = files.reduce({}) { |merged, file| merged.merge(read(file)) }
    return references if names.empty?

    names.map(&:to_s).to_h do |name|
      value = references.fetch(name) do
        raise Jets::Error, "Missing Parameter Store reference for #{name} in #{files.join(" or ")}."
      end
      [name, value]
    end
  end

  def self.read(file)
    path = Jets.root.join(file)
    return {} unless path.exist?

    raise Jets::Error, "Expected a regular reference file at #{file}." if path.symlink? || !path.file?

    entries = {}
    path.each_line.with_index(1) do |line, number|
      declaration = line.partition("#").first.strip
      next if declaration.empty?

      name, separator, parameter = declaration.partition("=").map(&:strip)
      location = "#{file}:#{number}"
      valid_name = name.match?(/\A[A-Za-z][A-Za-z0-9_]+\z/)
      valid_parameter = separator.empty? || valid_path?(parameter)
      if !valid_name || !valid_parameter
        raise Jets::Error, "Use NAME or NAME=/parameter/path in #{location}."
      end
      raise Jets::Error, "Duplicate variable in #{location}." if entries.key?(name)

      entries[name] = separator.empty? ? "SSM" : "ssm:#{parameter}"
    end
    entries
  end

  def self.valid_path?(parameter)
    parameter.length <= 1011 && !parameter.downcase.start_with?("/aws", "/ssm") &&
      parameter.match?(%r{\A(/[A-Za-z0-9_.-]+){1,15}\z})
  end
  private_class_method :read, :valid_path?
end
