# frozen_string_literal: true

require "active_support/concern"

module Jets
  class Turbine
    module Configurable
      extend ActiveSupport::Concern

      module ClassMethods
        delegate :config, to: :instance

        def inherited(base)
          raise "You cannot inherit from a #{superclass.name} child"
        end

        def instance
          @instance ||= new
        end

        def configure(&block)
          class_eval(&block)
        end

        private

        def respond_to_missing?(name, include_private = false)
          instance.respond_to?(name, include_private) || super
        end

        def method_missing(*args, &block)
          instance.send(*args, &block)
        end
      end
    end
  end
end
