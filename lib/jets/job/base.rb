require "json"

# Job public methods get turned into Lambda functions.
#
# Jets::Job::Base < Jets::Lambda::Functions
# Both Jets::Job::Base and Jets::Lambda::Functions have Dsl modules included.
# So the Jets::Job::Dsl overrides some of the Jets::Lambda::Functions behavior.
module Jets::Job
  class Base < Jets::Lambda::Functions
    include Dsl

    # non-DSL methods
    include Helpers::KinesisEvent
    include Helpers::LogEvent
    include Helpers::S3Event
    include Helpers::SnsEvent
    include Helpers::SqsEvent
    prepend Jets::ExceptionReporting::Process

    class << self
      def process(event, context, meth)
        job = new(event, context, meth)
        job.send(meth)
      end

      def perform_now(meth, event = {}, context = {})
        process(event, context, meth)
      end

      def perform_later(meth, event = {}, context = {})
        if on_lambda?
          target = deployed_function_name(meth)
          aws_lambda.invoke(function_name: target,
            payload: JSON.dump(event), invocation_type: "Event").payload&.read
        else
          Jets.logger.info "INFO: Not on AWS Lambda. In local mode perform_later executes the job with perform_now instead."
          perform_now(meth, event, context)
        end
      end

      private

      def deployed_function_name(meth)
        definition = all_public_definitions.fetch(meth.to_sym) do
          raise Jets::Error, "Unknown job method #{self}##{meth}"
        end
        name = "#{Jets.stack}-#{Jets::Names.function_suffix(self, meth)}"
        return name if name.size <= 64

        # CloudFormation assigns a physical name beyond Lambda's name limit.
        cfn.describe_stack_resource(stack_name: Jets.stack,
          logical_resource_id: "#{definition.namespace}Function").stack_resource_detail.physical_resource_id
      end

      def on_lambda?
        !!ENV["AWS_LAMBDA_FUNCTION_NAME"]
      end
    end
  end
end
