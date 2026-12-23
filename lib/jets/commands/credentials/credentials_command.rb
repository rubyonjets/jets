# frozen_string_literal: true

require "fileutils"
require "yaml"
require "shellwords"
require "active_support"

module Jets
  module Command
    class CredentialsCommand < Jets::Command::Base # :nodoc:
      include Helpers::Editor
      include EnvironmentArgument

      self.environment_desc = "Uses credentials from config/credentials/:environment.yml.enc encrypted by config/credentials/:environment.key key"

      no_commands do
        def help
          say "Usage:\n  #{self.class.banner}"
          say ""
          say self.class.desc
        end
      end

      desc "edit", "Edit encrypted app credentials in EDITOR"
      def edit
        load_credentials_application!
        exit 1 unless ensure_editor_available(command: "jets credentials:edit")
        editor = Shellwords.split(ENV.fetch("EDITOR"))
        abort "Set EDITOR to an editor that waits." if editor.empty?

        FileUtils.mkdir_p(File.dirname(content_path))
        if ENV["JETS_MASTER_KEY"].blank? && !File.exist?(key_path)
          abort "Provide the existing credentials key." if File.exist?(content_path)
          # Never display a generated key or reuse the Rails key generator,
          # which prints the key on first use.
          unless File.file?(".gitignore") && File.readlines(".gitignore", chomp: true).include?("/#{key_path}")
            File.open(".gitignore", "a") { |f| f.puts "\n/#{key_path}" }
          end
          File.open(key_path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
            file.write(ActiveSupport::EncryptedFile.generate_key)
          end
        end
        key = credentials.key.to_s
        validate_key!(key)
        credentials.change do |path|
          abort "Editor failed. Credentials unchanged." unless system(*editor, path.to_s)
          data = YAML.safe_load_file(path, aliases: true)
          abort "Use a YAML mapping for credentials." unless data.is_a?(Hash) || data.nil?
        end
        say "Finished editing #{content_path}."
      rescue ActiveSupport::MessageEncryptor::InvalidMessage
        abort "Cannot decrypt #{content_path}. Check your credentials key."
      rescue Psych::Exception
        abort "Invalid YAML. Credentials unchanged."
      end

      desc "show", "Print decrypted credentials to stdout"
      def show
        load_credentials_application!
        abort "No credentials file at #{content_path}. Use jets credentials:edit." unless File.file?(content_path)
        key = credentials.key.to_s
        abort "Provide the existing credentials key." if key.empty?
        validate_key!(key)
        $stdout.write(credentials.read)
      rescue ActiveSupport::MessageEncryptor::InvalidMessage
        abort "Cannot decrypt #{content_path}. Check your credentials key."
      end

      private

      def credentials
        Jets.application.encrypted(content_path, key_path: key_path)
      end

      def load_credentials_application!
        if options[:environment] && !options[:environment].match?(/\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z/)
          abort "Use an environment name without path separators."
        end
        extract_environment_option_from_argument(default_environment: nil)
        require_application!
      end

      def validate_key!(key)
        unless key.length == ActiveSupport::EncryptedFile.expected_key_length && key.match?(/\A[0-9a-f]+\z/i)
          abort "Invalid credentials key."
        end
      end

      def content_path
        @content_path ||= options[:environment] ? "config/credentials/#{options[:environment]}.yml.enc" : "config/credentials.yml.enc"
      end

      def key_path
        options[:environment] ? "config/credentials/#{options[:environment]}.key" : "config/master.key"
      end
    end
  end
end
