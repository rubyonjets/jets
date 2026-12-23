# The Go CLI launches this entry point under the selected bundle.
module Jets::LocalCommand
  # This command owns the process, including any threads started by Puma.
  def self.active?
    @active == true
  end

  def self.run(argv)
    @active = true
    command, *args = argv
    case command
    when "new"
      Jets::Command.invoke(:application, argv)
    when "generate", "server", "console", "routes", "runner", "dbconsole", "credentials:edit", "credentials:show", "credentials:help"
      Object.const_set(:APP_PATH, File.expand_path("config/application"))
      Jets::Command.invoke(command, args)
    else
      raise ArgumentError, "Unsupported local command: #{command}"
    end
  ensure
    @active = false
  end
end
