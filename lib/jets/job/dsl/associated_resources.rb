module Jets::Job::Dsl
  module AssociatedResources
    include Jets::ResourceDsl

    def resource(*args)
      begin
        id, body = Jets::ResourceDsl.declaration(:resource, args, associated: true)
      rescue Jets::Error => e
        raise Jets::Error, "Invalid resource on #{name}. #{e.message}"
      end
      @associated_resources ||= {}
      raise Jets::Error, "Duplicate resource #{id} on #{name}" if @associated_resources.key?(id)

      @associated_resources[id] = body
    end
    alias_method :associated_resources, :resource

    def associated_properties(options = {})
      raise Jets::Error, "Expected rule properties on #{name}" unless options.is_a?(Hash)

      @associated_properties ||= {}
      @associated_properties.deep_merge!(options)
    end
    alias_method :associated_props, :associated_properties

    # Extensions can assemble several explicitly named resources for one method.
    def with_fresh_properties(fresh_properties: true, multiple_resources: true)
      @associated_properties = nil if fresh_properties
      yield
    ensure
      @associated_properties = nil if fresh_properties
    end

    def register_definition(meth)
      if @associated_properties&.any?
        defaults = {
          "State" => "ENABLED",
          "Targets" => [{"Arn" => "!GetAtt {namespace}LambdaFunction.Arn", "Id" => "{namespace}RuleTarget"}]
        }
        resource("{namespace}EventsRule", "AWS::Events::Rule", defaults.merge(@associated_properties))
      end
      super(meth, resources: @associated_resources)
    ensure
      @associated_properties = @associated_resources = nil
    end
  end
end
