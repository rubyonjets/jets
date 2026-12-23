# Reuse clients across instances and warm Lambda invocations.
# Passing true refreshes the cached client for subsequent calls.
module Jets::AwsServices
  module GlobalMemoist
    CLIENTS = {}
    private_constant :CLIENTS

    def self.included(klass)
      klass.extend(Macros)
    end

    module Macros
      def global_memoize(*methods)
        const_defined?(:"GlobalMemoist#{object_id}") ?
          const_get(:"GlobalMemoist#{object_id}") : const_set(:"GlobalMemoist#{object_id}", Module.new)
        mod = const_get(:"GlobalMemoist#{object_id}")

        mod.class_eval do
          methods.each do |method|
            define_method(method) do |skip_cache = false|
              if CLIENTS.include?(method) && !skip_cache
                CLIENTS[method]
              else
                CLIENTS[method] = super()
              end
            end
          end
        end
        prepend mod
      end

      def global_memoize_class_method(*methods)
        singleton_class.class_eval do
          include GlobalMemoist

          global_memoize(*methods)
        end
      end
    end
  end
end
