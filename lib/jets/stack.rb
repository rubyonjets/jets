# Jets 5 resource groups become individual resources in the app stack.
# A reference carries its type so a queue URL cannot become a topic ARN.
class Jets::Stack
  Reference = Struct.new(:id, :type, :queue_properties, :display_name, :kms_master_key_id)

  class << self
    include Jets::AwsServices
    include Jets::ResourceDsl

    def inherited(child)
      unless child.name && self == Jets::Stack && child.name.match?(/\A[A-Z][A-Za-z0-9]*\z/) &&
          File.expand_path(caller_locations(1, 1).first.path) == Jets.root.join("app/shared/resources/#{child.name.underscore}.rb").to_s
        raise Jets::Error, "Declare shared stacks in app/shared/resources using one named class per file."
      end
      # Extend the reloadable group, keeping app code off the gem's base class.
      Dir.glob("app/shared/extensions/*.rb", base: Jets.root).each do |file|
        mod = Jets::Klass.from_path(file)
        raise Jets::Error, "Expected an extension module in #{file}" unless mod.instance_of?(Module)
        child.extend(mod)
      end
    end

    def new_class(*)
      raise Jets::Error, "Dynamic shared stacks are unsupported."
    end

    def sqs_queue(key, properties = {})
      settings = Jets::QueueProperties.parse(properties, name)
      declare(:sqs, key, queue_properties: settings.presence)
    end

    def sns_topic(key, properties = {})
      declare(:sns, key, **Jets::TopicProperties.parse(properties, name))
    end

    def resources
      @resources ||= {}
    end

    def depends_on(*groups)
      groups.each do |key|
        unless key.to_s.match?(/\A[a-z][a-z0-9_]*\z/)
          raise Jets::Error, "Invalid dependency on #{name}"
        end
        declarations[:depends_on] |= [key.to_s.camelize]
      end
    end

    def resource(*args)
      register(:resource, args)
    end

    def parameter(*args)
      register(:parameter, args)
    end

    def output(*args)
      id = register(:output, args)
      outputs[id] = "Shared#{name}Output#{id}"
    end

    def function(key, settings = {})
      path = key.to_s
      unless path.match?(/\A[a-z][a-z0-9]*(_[a-z][a-z0-9]*)*\z/) && settings.is_a?(Hash)
        raise Jets::Error, "Use a snake_case Ruby handler name and settings for function on #{name}"
      end
      if functions.key?(path) || declarations[:resources].key?(path.camelize) || declarations[:parameters].key?(path.camelize) || resources.key?(path)
        raise Jets::Error, "Duplicate function #{key} on #{name}"
      end
      functions[path] = settings
    end
    alias_method :ruby_function, :function
    alias_method :lambda_function, :function

    def functions
      @functions ||= {}
    end

    def logical_id(value)
      value.to_s.camelize
    end

    def permission(key, properties = {})
      id = resource(key, "AWS::Lambda::Permission", properties)
      settings = declarations[:resources].fetch(id).fetch("Properties")
      settings["Action"] = "lambda:InvokeFunction" unless settings.key?("Action")
      id
    end

    def cloudwatch_alarm(key, properties = {})
      resource(key, "AWS::CloudWatch::Alarm", properties)
      output(key)
    end

    def s3_bucket(key, properties = {})
      resource(key, "AWS::S3::Bucket", properties)
      output(key)
    end

    def iam_role(key, properties = {})
      resource(key, "AWS::IAM::Role", properties)
      output(key)
    end

    def sns_subscription(key, properties = {})
      resource(key, "AWS::SNS::Subscription", properties)
    end

    def sns_topic_policy(key, properties = {})
      resource(key, "AWS::SNS::TopicPolicy", properties)
    end

    def declarations
      @declarations ||= {name: name, resources: {}, parameters: {}, outputs: {}, depends_on: []}
    end

    def declared?
      functions.any? || resources.any? || declarations[:resources].any? || declarations[:outputs].any?
    end

    def lookup(key)
      raise Jets::Error, "Cannot look up shared outputs during export" if Jets::AppDefinition.exporting?
      id = outputs.fetch(key.to_s.camelize) { raise Jets::Error, "Unknown output #{key} on #{name}" }
      stack = cfn.describe_stacks(stack_name: Jets.stack).stacks.fetch(0)
      stack.outputs.find { |item| item.output_key == id }&.output_value ||
        raise(Jets::Error, "Missing output #{id} on #{Jets.stack}")
    end

    private

    def outputs
      @outputs ||= {}
    end

    def register(kind, args)
      id, attributes = Jets::ResourceDsl.declaration(kind, args)
      taken = if kind == :output
        outputs.key?(id)
      else
        declarations[:resources].key?(id) || declarations[:parameters].key?(id) ||
          (resources.keys + functions.keys).any? { |key| key.camelize == id }
      end
      raise Jets::Error, "Duplicate #{kind} #{id} on #{name}" if taken

      declarations.fetch(:"#{kind}s")[id] = attributes
      id
    end

    def declare(type, key, queue_properties: nil, display_name: nil, kms_master_key_id: nil)
      key = key.to_s
      label = key.camelize
      unless key.match?(/\A[a-z][a-z0-9]*(_[a-z0-9]+)*\z/) && !outputs.key?(label) &&
          !functions.key?(key) && !declarations[:resources].key?(label) && !declarations[:parameters].key?(label) &&
          !(type == :sqs && outputs.key?("#{label}Url"))
        raise Jets::Error, "Invalid or duplicate shared resource #{key} on #{name}"
      end
      id = "Shared#{name}#{key.camelize}#{(type == :sqs) ? "Queue" : "Topic"}"
      resources[key] = Reference.new(id, type, queue_properties, display_name, kms_master_key_id).freeze
      outputs[label] = id
      outputs["#{label}Url"] = "#{id}Url" if type == :sqs
    end
  end
end
