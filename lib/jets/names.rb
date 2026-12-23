class Jets::Names
  def self.function_suffix(klass, meth)
    # Match the CLI's JobPath even with application-specific inflections.
    name = klass.to_s.gsub("::", "-")
      .gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2')
      .gsub(/([a-z0-9])([A-Z])/, '\1_\2').downcase
    [name, meth].compact.join("-")
  end

  def self.parent_stack_name
    Jets.stack
  end
end
