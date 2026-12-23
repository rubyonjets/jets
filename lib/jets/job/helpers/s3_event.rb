module Jets::Job::Helpers
  module S3Event
    CREATED = {
      "PutObject" => "Put", "POST Object" => "Post",
      "CopyObject" => "Copy", "CompleteMultipartUpload" => "CompleteMultipartUpload"
    }.freeze

    REMOVED = {
      "Permanently Deleted" => "Delete", "Delete Marker Created" => "DeleteMarkerCreated"
    }.freeze

    def s3_events
      if event["source"] == "aws.s3" && ["Object Created", "Object Deleted"].include?(event["detail-type"])
        detail = event["detail"]
        return [] unless detail.is_a?(Hash) && detail["bucket"].is_a?(Hash) && detail["object"].is_a?(Hash)
        return [] unless detail["bucket"]["name"].present? && detail["object"]["key"].present?

        # Preserve the familiar helper keys while leaving the raw event intact.
        object = detail["object"].deep_dup
        object["eTag"] = object.delete("etag") if object.key?("etag")
        object["versionId"] = object.delete("version-id") if object.key?("version-id")
        name = if event["detail-type"] == "Object Deleted"
          removal = REMOVED[detail["deletion-type"]]
          return [] unless detail["reason"] == "DeleteObject" && removal

          "ObjectRemoved:#{removal}"
        else
          "ObjectCreated:#{CREATED.fetch(detail["reason"], detail["reason"])}"
        end
        return [ActiveSupport::HashWithIndifferentAccess.new(
          eventSource: "aws:s3", awsRegion: event["region"], eventTime: event["time"],
          eventName: name,
          s3: {bucket: detail["bucket"].deep_dup, object: object}
        )]
      end

      # Also accept captured Jets 5 SNS payloads in local tests.
      Array(event["Records"]).flat_map do |record|
        message = record.dig("Sns", "Message")
        next [] unless message.is_a?(String)

        Array(JSON.parse(message)["Records"]).filter_map do |entry|
          ActiveSupport::HashWithIndifferentAccess.new(entry) if entry["s3"]
        end
      end
    end
    alias_method :s3_event_payloads, :s3_events

    def s3_events?
      s3_events.any?
    end
    alias_method :s3_event_payloads?, :s3_events?

    def s3_objects
      s3_events.map do |record|
        record["s3"]["object"]
      end
    end

    def s3_objects?
      s3_events.any? { |r| r.dig("s3", "object") }
    end

    # Deprecated methods below
    def s3_event
      puts "WARN: s3_event is deprecated".color(:yellow)
      puts "It can possibly drop events when they come in extremely fast."
      puts "Use s3_events instead"
      s3_events.first
    end

    def s3_object
      puts "WARN: s3_object is deprecated".color(:yellow)
      puts "It can possibly drop events when they come in extremely fast."
      puts "Use s3_objects instead"
      s3_objects.first
    end
  end
end
