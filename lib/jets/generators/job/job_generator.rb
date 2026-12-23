module Jets # :nodoc:
  class Generators # :nodoc:
    class JobGenerator < Rails::Generators::NamedBase # :nodoc:
      desc "Create a Jets job in app/jobs"

      class_option :name, aliases: :n, default: "perform", desc: "The method name for job"
      class_option :type, aliases: :t, default: "scheduled", enum: %w[scheduled sqs sns s3 rule log iot dynamodb kinesis], desc: "The job event type"

      class_option :table, type: :string, desc: "Table name before the namespace or a stream ARN for --type=dynamodb"
      class_option :stream, type: :string, desc: "Kinesis stream name or ARN for --type=kinesis"
      class_option :log_group, type: :string, desc: "Existing CloudWatch Logs group for --type=log"
      class_option :topic, type: :string, desc: "Existing standard SNS topic name or ARN (default: create a topic)"
      class_option :bucket, type: :string, desc: "Existing S3 bucket with EventBridge enabled"

      def self.exit_on_failure?
        true
      end

      def self.default_generator_root
        __dir__
      end

      def self.banner
        "jets generate job #{arguments.map(&:usage).join(" ")} [options]"
      end

      def create_job_file
        {table: "dynamodb", stream: "kinesis", log_group: "log"}.each do |flag, type|
          if options[flag] && (options[:type] != type || options[flag].blank?)
            raise Thor::Error, "Use --#{flag.to_s.tr("_", "-")} with a name or ARN and --type=#{type}."
          end
        end
        if options[:topic]
          raise Thor::Error, "Use --topic only with --type=sns." unless options[:type] == "sns"
          unless Jets::Job::Dsl::SnsEvent.topic_reference(options[:topic])&.fetch(:mode) == "existing"
            raise Thor::Error, "Pass an existing standard SNS topic name or ARN, or omit --topic to create one."
          end
        end
        if options[:type] == "s3" && options[:bucket].blank?
          raise Thor::Error, "Pass --bucket with an existing S3 bucket that sends events to EventBridge."
        elsif options[:type] != "s3" && options[:bucket]
          raise Thor::Error, "Use --bucket only with --type=s3."
        end

        template "event_types/#{options[:type]}.rb", File.join("app/jobs", class_path, "#{file_name}_job.rb")

        if File.file?(File.join(destination_root, "spec/spec_helper.rb"))
          template "job_spec.rb", File.join("spec/jobs", class_path, "#{file_name}_job_spec.rb")
        end

        in_root do
          if behavior == :invoke && !File.exist?(application_job_file_name)
            template "application_job.rb", application_job_file_name
          end
        end
      end

      private

      def file_name
        @_file_name ||= super.sub(/_job\z/i, "")
      end

      def application_job_file_name
        @application_job_file_name ||= if mountable_engine?
          "app/jobs/#{namespaced_path}/application_job.rb"
        else
          "app/jobs/application_job.rb"
        end
      end
    end
  end
end
