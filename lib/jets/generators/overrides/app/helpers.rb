module Jets::Generators::Overrides::App
  module Helpers
    private

    def set_initial_variables
      @project_name = File.basename(destination_root)
      @app_namespace = @project_name.tr("-", "_").gsub(/[^a-zA-Z_0-9]/, "").camelize
      @database_name = @project_name.tr("-", "_")

      @database = options[:mode] == "api" && options[:database]
    end

    def copy_project
      excludes = %w[bin]
      excludes += %w[database.yml db models/application_record] unless @database
      if options[:mode] == "job"
        excludes += %w[config.ru config/dynamodb.yml config/initializers controllers helpers Procfile public routes]
      end
      directory ".", ".", exclude_pattern: Regexp.union(excludes)
    end

    def git_first_commit
      return if options[:skip_git] || options[:pretend]
      return unless git_installed? && git_credentials_set?
      run("git add .")
      run("git commit -m 'first commit'")
    end

    def git_installed?
      system("type git > /dev/null 2>&1")
    end

    # In order to automatically create first commit
    # the user needs to have their credentials set
    def git_credentials_set?
      %w[user.name user.email].all? do |key|
        system("git", "config", "--get", key, out: File::NULL)
      end
    end
  end
end
