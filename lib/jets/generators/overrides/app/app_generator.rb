require "rails/generators"
require "rails/generators/rails/app/app_generator"

module Jets::Generators::Overrides::App
  # Allows overriding generator creation of the Gemfile, README, etc.
  # See: Rails::AppBuilder for the full list of overridable methods.
  class AppBuilder < Rails::AppBuilder
  end

  module AppBaseOverrides
    extend ActiveSupport::Concern

    DATABASES = Rails::Generators::Database::DATABASES

    module ClassMethods
      # Override to support jets options only
      def add_shared_options_for(name)
        class_option :skip_bundle, type: :boolean, aliases: "-B", desc: "Skip bundle installation"
        class_option :skip_git, type: :boolean, aliases: "-G", desc: "Skip Git initialization"
        class_option :local, type: :boolean, hide: true, desc: "Install only locally available gems"
        class_option :name, type: :string, aliases: "-n",
          desc: "Name of the app"

        class_option :template, type: :string, aliases: "-m",
          desc: "Path to some #{name} template (can be a filesystem path or URL)"

        class_option :database, type: :string, aliases: "-d", default: "mysql",
          desc: "Preconfigure for selected database (options: #{DATABASES.join("/")})"

        class_option :mode, type: :string, default: "api", enum: %w[api job],
          desc: "Choose an API or job-only app"
      end

      # Prepend jets_template_path to source_paths so that the jets templates
      # can override the rails templates.
      def source_paths
        rails_templates_path = Rails::Generators::AppGenerator.source_root
        [jets_templates_path, rails_templates_path] + super
      end

      def jets_templates_path
        File.join(jets_generator_root, "templates")
      end

      def jets_generator_root
        File.expand_path(__dir__)
      end

      def banner # :doc:
        "jets new #{arguments.map(&:usage).join(" ")} [options]"
      end

      def usage_path
        path = File.join(jets_generator_root, "USAGE")
        if File.exist?(path)
          path
        else
          super
        end
      end

      # We want to exit on failure to be kind to other libraries
      # This is only when accessing via CLI
      def exit_on_failure?
        true
      end
    end
  end

  class AppGenerator < Rails::Generators::AppBase
    include AppBaseOverrides
    include Helpers

    add_shared_options_for "application"

    public_task :set_default_accessors!
    public_task :create_root
    # public_task :target_rails_prerelease

    # The Rails way generates a project piecemeal like so:
    #
    #   def create_root_files
    #     build(:readme)
    #     build(:rakefile)
    #   end
    #
    # The Jets way generates the entire project at once.
    #
    # We first create the entire project at once because it's easier to maintain.
    # But we can also use the Rails way to generate piecemeal and leverage
    # the existing Rails generators.

    public_task :set_initial_variables
    public_task :copy_project

    def create_root_files
      build(:version_control) unless options[:skip_git]
    end

    # Use the generated Gemfile even when Go launched us in the development
    # generator bundle. Never re-enter the jets executable during setup.
    def run_bundle
      return unless bundle_install?

      args = ["bundle", "install"]
      args << "--local" if options[:local]
      args << "--quiet" if options[:quiet]
      Bundler.with_unbundled_env do
        abort "Bundle installation failed in #{destination_root}" unless system(*args)
      end
    end

    public_task :git_first_commit

    private

    def gemfile_entries # :doc:
      if options[:database].nil? # --no-database
        return []
      end

      [
        database_gemfile_entry
      ].flatten.compact.select(&@gem_filter)
    end

    def get_builder_class
      AppBuilder
    end
  end
end

# Keeps zeitwerk happy
Jets::Generators::AppGenerator = Jets::Generators::Overrides::App::AppGenerator
