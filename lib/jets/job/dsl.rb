require "active_support"

module Jets::Job::Dsl
  extend ActiveSupport::Concern

  included do
    class << self
      include Jets::AwsServices
      include AssociatedResources
      include EventSourceMapping
      include IotEvent
      include LogEvent
      include RuleEvent
      include S3Event
      include SnsEvent
      include SqsEvent
      include StreamEvent

      def depends_on(*names)
        options = names.last.is_a?(Hash) ? names.pop : {}
        prefix = options.fetch(:class_prefix, false)
        unless (options.keys - [:class_prefix]).empty? && [true, false].include?(prefix)
          raise Jets::Error, "Use class_prefix: true or false with depends_on on #{name}"
        end
        @shared_dependencies ||= []
        names.each do |key|
          file = "app/shared/resources/#{key}.rb"
          unless key.to_s.match?(/\A[a-z][a-z0-9_]*\z/) && Jets.root.join(file).file?
            raise Jets::Error, "Unknown shared resource group #{key} for depends_on on #{name}"
          end
          stack = Jets::Klass.from_path(file)
          raise Jets::Error, "Expected a Jets::Stack in #{file}" unless stack.is_a?(Class) && stack < Jets::Stack
          @shared_dependencies |= [[stack, prefix]]
        end
      end

      def shared_dependencies
        inherited = superclass.respond_to?(:shared_dependencies) ? superclass.shared_dependencies : []
        inherited | Array(@shared_dependencies)
      end

      def shared_stacks
        shared_dependencies.map(&:first).uniq
      end

      def shared_reference(reference)
        key = reference.fetch("Ref")
        matches = shared_dependencies.flat_map do |stack, prefixed|
          prefix = prefixed ? stack.name : ""
          stack.resources.filter_map { |label, entry| entry if prefix + label.camelize == key }
        end
        unless matches.one?
          raise Jets::Error, "Expected one depends_on group defining #{key} for #{name}"
        end
        matches.first
      end

      # A legacy trigger must never disappear from an offline deployment.
      # Payload helpers on job instances remain available.
      %i[event_pattern events_rule].each do |trigger|
        define_method(trigger) do |*|
          raise Jets::Error, "Jets 7 cannot deploy #{trigger} on #{name}. Keep this trigger on the original stack until you have a replacement."
        end
      end

      private

      # Jets 5 accepts both Ruby and CloudFormation property names.
      # Never discard a typo in a filter or a disabled flag.
      def event_options(trigger, options, allowed)
        unless options.is_a?(Hash)
          raise Jets::Error, "Expected a hash for #{trigger} on #{name}"
        end
        options.each_with_object({}) do |(key, value), result|
          option = key.to_s.underscore.to_sym
          unless allowed.include?(option) && !result.key?(option)
            raise Jets::Error, "Unsupported or duplicate #{key} for #{trigger} on #{name}"
          end
          result[option] = value
        end
      end

      def check_event_numbers(trigger, settings, ranges)
        ranges.each do |key, range|
          next unless settings.key?(key)
          unless settings[key].is_a?(Integer) && range.cover?(settings[key])
            raise Jets::Error, "Invalid #{key} for #{trigger} on #{name}. Expected an integer in #{range}"
          end
        end
      end

      def record_event(options, event)
        unless options.is_a?(Hash) && options.except(:enabled).empty?
          raise Jets::Error, "Unsupported #{event[:type]} options on #{name} in app definition v1"
        end
        case options.fetch(:enabled, true)
        when false
          event[:enabled] = false
        when true
          # Enabled is the default in definition v1.
        else
          raise Jets::Error, "Expected enabled: true or false on #{name} for #{event[:type]}"
        end
        (@events ||= []) << event
      end
    end
  end
end
