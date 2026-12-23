module Jets::Lambda
  class Definition
    include Jets::Util::Camelize

    attr_accessor :class_name, :type
    attr_reader :events, :meth, :properties, :resources
    def initialize(class_name, meth, options = {})
      @class_name = class_name.to_s
      @meth = meth
      @events = options[:events] || []
      @resources = options[:resources] || {}
      @options = options
      @type = options[:type] || get_type  # controller, job, or function
      @properties = camelize(options[:properties]) || {}
      @properties.merge!(options[:policies]) if options[:policies]
    end

    def name
      @meth
    end

    def public_meth?
      # For anonymous classes (app/functions/hello.rb) the class name will be blank.
      # These types of classes are treated specially and has only one handler method
      # that is registered. So we know it is public.
      return true if @class_name.nil? || @class_name == ""

      klass = @class_name.constantize
      public_methods = klass.public_instance_methods
      public_methods.include?(meth.to_sym)
    end

    # The get_type method works for controller and job classes.
    #
    # Usually able to get the type from the class name. Examples:
    #
    #   PostsController => controller
    #   HardJob => job
    #
    # However, for function types, we are not able to get the type for multiple of
    # reasons.  First, function types are allowed to be named with or without
    # _function.  Examples:
    #
    #   path => class => type
    #   app/functions/hello.rb => Hello => function
    #   app/functions/hello_function.rb => HelloFunction => function
    #
    # The second reason is that functions are not regular ruby classes. Instead they
    # are anonymous classes created with Class.new.  When classes are created with
    # Class.new the method_added hook has "" (blank string) as the self class name.
    # We add the class_type to the task later on as we are constructing the class
    # as part of the Class.new logic.
    #
    # For controller and job standard ruby classes though it can easily be
    # determinated as part of initialization. So we get the type for convenience then.
    #
    # For anonymous function classes, we just set to nil and will later fix in
    # FunctionConstructor.
    #
    # Returns: "controller", "job" or nil
    def get_type
      unless @class_name.empty? # when anonymous class is created with Class.new
        @class_name.underscore.split("_").last # controller, job or rule
      end
    end

    def namespace
      # Match the CLI even when the application registers custom acronyms.
      suffix = @meth.to_s.split("_").map { |part| part.sub(/\A./, &:upcase) }.join
      @class_name.delete(":") + suffix
    end
  end
end
