# The Ruby DSL describes one local namespace. The CLI binds its references
# only after it has seen all the declarations, including forward references.
module Jets::ResourceDsl
  # Payload keys belong to the publisher. EventBridge also supports Ruby
  # symbol shorthand such as :user_identity for userIdentity.
  class ResourceCamelizer < Jets::Camelizer
    def self.camelize_key(key, parents = [], type = nil)
      if type == "AWS::SNS::Subscription" && parents.first(2) == %w[Properties FilterPolicy]
        return key.to_s
      end

      if type == "AWS::Events::Rule" && key.is_a?(String) && parents.first(3) == %w[Properties EventPattern detail]
        return key
      end

      super
    end
  end
  private_constant :ResourceCamelizer

  def ref(key)
    {"Ref" => key.to_s.camelize}
  end

  def get_att(*parts, autoformat: true)
    parts = parts.flatten
    parts = parts.first.to_s.split(".", 2) if parts.one?
    raise Jets::Error, "Expected a resource and attribute for get_att" unless parts.size == 2

    {"Fn::GetAtt" => parts.map { |item| autoformat ? item.to_s.camelize : item.to_s }}
  end

  def sub(value)
    {"Fn::Sub" => value}
  end

  def self.declaration(kind, args, associated: false)
    key, body, props = args
    if args.one? && key.is_a?(Hash) && key.size == 1
      key, body = key.first
    elsif kind == :resource && args.size.between?(2, 3) && body.is_a?(String)
      raise Jets::Error, "Expected resource properties" if args.size == 3 && !props.is_a?(Hash)
      body = {Type: body, Properties: props || {}}
    elsif kind == :parameter && args.size == 2 && body.is_a?(String)
      body = {Default: body}
    elsif kind == :output && args.one?
      body = {Value: {"Ref" => key.to_s.camelize}}
    elsif kind == :output && args.size == 2 && body.is_a?(String)
      body = {Value: body}
    elsif args.size != 2
      raise Jets::Error, "Invalid #{kind} declaration"
    end
    id = key.to_s.camelize
    logical_name = associated ? id.delete_prefix("{namespace}") : id
    unless logical_name.match?(/\A[A-Z][A-Za-z0-9]*\z/) && body.is_a?(Hash)
      raise Jets::Error, "Expected one logical name and properties for #{kind}"
    end
    attributes = ResourceCamelizer.transform(body)
    if attributes.size != body.size
      raise Jets::Error, "Duplicate attribute on #{kind} #{id}"
    end
    attributes["Type"] ||= "String" if kind == :parameter
    [id, attributes]
  end
end
