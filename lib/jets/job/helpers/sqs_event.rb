module Jets::Job::Helpers
  module SqsEvent
    def sqs_events
      records = event["Records"]
      return [] unless records
      records.each_with_index.map do |record, index|
        body = record["body"] if record.is_a?(Hash)
        payload = JSON.parse(body, create_additions: false) if body.is_a?(String)
        raise JSON::ParserError unless payload.is_a?(Hash)

        payload.with_indifferent_access
      rescue JSON::ParserError
        raise JSON::ParserError, "sqs_events expects a JSON object in Records[#{index}].body", cause: nil
      end
    end
    alias_method :sqs_event_payloads, :sqs_events

    def sqs_events?
      event["Records"]&.any? { |r| r.dig("body") }
    end
    alias_method :sqs_event_payloads?, :sqs_events?

    # Deprecated methods below
    def sqs_event_payload
      puts "WARN: sqs_event_payload is deprecated".color(:yellow)
      puts "It can possibly drop events when they come in extremely fast."
      puts "Use sqs_events instead"
      sqs_events.first
    end
  end
end
