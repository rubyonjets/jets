module Jets::Job::Dsl
  module S3Event
    # The bucket belongs to the application owner. Jets listens for object
    # events without taking over any of its existing notifications.
    def s3_event(bucket, options = {})
      unless options.is_a?(Hash) && options.fetch(:via, :eventbridge) == :eventbridge
        raise Jets::Error, "s3_event only supports EventBridge. Enable EventBridge on the existing bucket and remove the via option."
      end
      unless bucket.is_a?(String) && bucket.match?(/\A[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]\z/)
        raise Jets::Error, "Supply the name of an existing S3 bucket on #{name}"
      end

      settings = event_options(:s3_event, options.except(:via), %i[enabled prefix suffix events])
      event = {type: "s3_object_created", bucket: bucket}
      filters = settings.except(:enabled)
      event[:s3_filters] = Jets::S3Filters.build(filters) if filters.any?
      record_event(settings.slice(:enabled), event)
    end
  end
end
