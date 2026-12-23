# Load Dynomite through the app bundle so its engine selects the Jets namespace.
namespace :dynamodb do
  unless Rake::Task.task_defined?("dynamodb:generate")
    desc "Generate a Dynomite migration (NAME=create_products PARTITION_KEY=category SORT_KEY=sku)"
    task :generate do
      name = ENV["NAME"].to_s
      action = ENV.fetch("DYNAMODB_ACTION") { "#{name.split("_").first}_table" }
      table = ENV.fetch("DYNAMODB_TABLE") { name.sub(/\A(create|update|delete)_/, "") }
      unless name.match?(/\A[a-z][a-z0-9_]*\z/) && table.match?(/\A[a-z][a-z0-9_]*\z/) &&
          %w[create_table update_table delete_table].include?(action)
        abort "Use NAME=create_products, update_products or delete_products, or specify DYNAMODB_ACTION and DYNAMODB_TABLE."
      end

      options = {partition_key: ENV.fetch("PARTITION_KEY", "id"), sort_key: ENV["SORT_KEY"]}
      options.compact.each_value do |key|
        unless key.match?(/\A[a-zA-Z_][a-zA-Z0-9_]*(?::(?:string|number|binary))?\z/)
          abort "Use a key name with an optional type, such as sku:number."
        end
      end

      generator = Dynomite::Migration::Generator.new(name, options.merge(action: action, table_name: table))
      path = generator.migration_path
      # Dynomite identifies migrations by timestamp alone, even for different names.
      version = File.basename(path).split("-").first
      dir = File.dirname(path)
      FileUtils.mkdir_p(dir)
      File.open(dir, "r") do |lock|
        lock.flock(File::LOCK_EX)
        if Dir.children(dir).any? { |file| file.start_with?("#{version}-", "#{version}_") }
          abort "Another migration uses version #{version}. Wait a second and try again."
        end
        # Dynomite 2.0 emits an invalid Ruby symbol for typed partition keys.
        code = generator.migration_code.sub("t.partition_key :#{options[:partition_key]}") do
          "t.partition_key #{options[:partition_key].dump}"
        end
        # A numeric id cannot also be the template's default string index.
        code.sub!("t.add_gsi :id", "t.add_gsi :updated_at") if options[:partition_key].start_with?("id:")
        code.sub!("https://rubyonjets.com/docs/database/dynamodb/migration/", "https://rubyonjets.com/docs/v7/database/dynamodb/#run-a-migration")
        File.write(path, code, mode: "wx")
      end
      puts "Review #{path} before running bundle exec rake dynamodb:migrate."
    end
  end

  unless Rake::Task.task_defined?("dynamodb:migrate")
    desc "Run pending Dynomite migrations in the app's DynamoDB namespace"
    task migrate: :environment do
      Dynomite::Migration::Runner.new.run
    end
  end

  unless Rake::Task.task_defined?("dynamodb:seed")
    desc "Run dynamodb/seeds.rb with the app loaded"
    task seed: :environment do
      abort "Create dynamodb/seeds.rb before seeding." unless File.file?("dynamodb/seeds.rb")
      Dynomite::Seed.new.run
    end
  end
end
