require "base64"
require "json"
require "stringio"
require "zlib"

module Jets::Job::Helpers
  module LogEvent
    def log_event
      encoded = event["awslogs"]["data"]
      compressed_string = Base64.decode64(encoded)
      data = JSON.parse(Zlib.gunzip(compressed_string), create_additions: false)
      raise JSON::ParserError unless data.is_a?(Hash)

      data.with_indifferent_access
    rescue JSON::ParserError
      raise JSON::ParserError, "log_event expects a JSON object in the decoded awslogs.data", cause: nil
    end

    def log_event?
      !!event.dig("awslogs", "data")
    end
  end
end
