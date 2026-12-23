module Jets::Lambda::Dsl
  extend ActiveSupport::Concern

  def lambda_functions
    self.class.lambda_functions
  end

  included do
    class << self
      extend Memoist

      def class_properties(options = nil)
        if options
          @class_properties ||= {}
          @class_properties.deep_merge!(options)
        else
          @class_properties || {}
        end
      end
      alias_method :class_props, :class_properties

      def properties(options = {})
        @properties ||= {}
        @properties.deep_merge!(options)
      end
      alias_method :props, :properties

      def class_environment(hash)
        environment = standardize_env(hash)
        class_properties(Environment: environment)
      end
      alias_method :class_env, :class_environment

      def environment(hash)
        environment = standardize_env(hash)
        properties(Environment: environment)
      end
      alias_method :env, :environment

      # Allows user to pass in hash with or without the :variables key.
      def standardize_env(hash)
        unless hash.is_a?(Hash)
          raise Jets::Error, "Set environment variables on #{name} with a hash."
        end
        if hash.size == 1 && %w[variables Variables].include?(hash.keys.first.to_s) && hash.values.first.is_a?(Hash)
          hash = hash.values.first
        end
        {Variables: hash}
      end

      # Convenience method that set properties. List based on https://amzn.to/2oSph1P
      # Not all properites are included because some properties are not meant to be set
      # directly. For example, function_name is a calculated setting by Jets.
      PROPERTIES = %W[
        dead_letter_config
        description
        ephemeral_storage
        handler
        kms_key_arn
        memory_size
        reserved_concurrent_executions
        role
        runtime
        timeout
        tracing_config
        vpc_config
        tags
      ]
      PROPERTIES.each do |property|
        # Example:
        #   def timeout(value)
        #     properties(timeout: value)
        #   end
        #
        #   def class_timeout(value)
        #     class_properties(timeout: value)
        #   end
        class_eval <<~CODE, __FILE__, __LINE__ + 1
          def #{property}(value)
            properties(#{property}: value)
          end

          def class_#{property}(value)
            class_properties(#{property}: value)
          end
        CODE
      end
      # More convenience aliases
      alias_method :memory, :memory_size
      alias_method :class_memory, :class_memory_size
      alias_method :desc, :description
      alias_method :class_desc, :class_description

      %i[iam_policy managed_iam_policy].each do |setting|
        define_method(setting) do |*entries|
          @policies ||= {}
          (@policies[setting] ||= []).concat(entries.flatten)
        end

        define_method("class_#{setting}") do |*entries|
          @class_properties ||= {}
          (@class_properties[setting] ||= []).concat(entries.flatten)
        end
      end

      %i[resource associated_resources associated_properties associated_props
        with_fresh_properties depends_on ref sub].each do |setting|
        define_method(setting) do |*|
          raise Jets::Error, "Jets 7 cannot deploy #{setting} on #{name}. Keep the original stack until you have migrated its resources."
        end
      end

      # meth is a Symbol
      def method_added(meth)
        return if %w[initialize method_missing].include?(meth.to_s)
        return unless public_method_defined?(meth)

        register_definition(meth)
      end

      def register_definition(meth, resources: nil)
        all_definitions[meth] = Jets::Lambda::Definition.new(name, meth, events: @events, properties: @properties, policies: @policies, resources: resources)
        @events = nil
        @properties = nil
        @policies = nil
        true
      end

      # Returns the all definitions for this class with their method names as keys.
      #
      # ==== Returns
      # OrderedHash:: An ordered hash with definitions names as keys and definition
      #               objects as values.
      #
      def all_definitions
        @all_definitions ||= ActiveSupport::OrderedHash.new
      end
      # Do not call all definitions outside this class, instead use: definitions or lambda functions
      private :all_definitions

      # Goes up the class inheritance chain to build the definitions.
      #
      # Example heirarchy:
      #
      #   Jets::Lambda::Functions > Jets::Controller::Base > ApplicationController ...
      #     > PostsController > ChildPostsController
      #
      # Do not include definitions from the direct subclasses of Jets::Lambda::Functions
      # because those classes are abstract.  Dont want those methods to be included.
      def find_all_definitions(options = {})
        public = options[:public].nil? || options[:public]
        klass = self
        direct_subclasses = Jets::Lambda::Functions.subclasses
        lookup = []

        # Go up class inheritance and builds lookup structure in memory
        until direct_subclasses.include?(klass)
          lookup << klass.send(:all_definitions) # one place we want to call private all_definitions method
          klass = klass.superclass
        end
        merged_definitions = ActiveSupport::OrderedHash.new
        # Go back down the class inheritance chain in reverse order and merge the definitions
        lookup.reverse_each do |definitions_hash|
          # definitions_hash is a result of all_definitions. Example: PostsController.all_definitions
          merged_definitions.merge!(definitions_hash)
        end

        # Inherited methods run on the child job. Leave the parent definition intact.
        merged_definitions.transform_values! do |definition|
          definition.dup.tap { |copy| copy.class_name = name }
        end

        # Methods can be made private with the :private keyword after the method has been defined.
        # To account for this, loop back thorugh all the methods and check if the method is indeed public.
        definitions = ActiveSupport::OrderedHash.new
        merged_definitions.each do |meth, definition|
          if public
            definitions[meth] = definition if definition.public_meth?
          else
            definitions[meth] = definition unless definition.public_meth?
          end
        end
        definitions
      end
      memoize :find_all_definitions

      def all_public_definitions
        find_all_definitions(public: true)
      end

      def all_private_definitions
        find_all_definitions(public: false)
      end

      # Returns the definitions for this class in Array form.
      #
      # ==== Returns
      # Array of definition objects
      #
      def definitions
        all_public_definitions.values
      end

      # The public methods defined in the project app class ulimately become
      # lambda functions.
      #
      # Example return value:
      #   [:index, :new, :create, :show]
      def lambda_functions
        all_public_definitions.keys
      end
    end # end of class << self
  end # end of included
end
