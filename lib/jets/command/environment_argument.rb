# frozen_string_literal: true

require "active_support"
require "active_support/core_ext/class/attribute"

module Jets
  module Command
    module EnvironmentArgument # :nodoc:
      extend ActiveSupport::Concern

      included do
        no_commands do
          class_attribute :environment_desc, default: "Selects the Jets deployment environment (dev, test, prod or a custom name)."
        end
        class_option :environment, aliases: "-e", type: :string, desc: environment_desc
      end

      private

      def extract_environment_option_from_argument(default_environment: Jets::Command.environment)
        self.options = options.merge(environment: options[:environment] || default_environment)
        # Keep short and custom deployment names intact before loading the app.
        ENV["JETS_ENV"] = options[:environment]
      end
    end
  end
end
