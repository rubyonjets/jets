require "aws-sdk-cloudformation"
require "aws-sdk-cloudwatchlogs"
require "aws-sdk-dynamodb"
require "aws-sdk-lambda"
require "aws-sdk-s3"
require "aws-sdk-sts"
require "aws-sdk-sns"
require "aws-sdk-sqs"

require "aws_mfa_secure/ext/aws" # add MFA support

module Jets::AwsServices
  include GlobalMemoist

  def cfn
    Aws::CloudFormation::Client.new(aws_options)
  end
  global_memoize :cfn

  def dynamodb
    Aws::DynamoDB::Client.new(aws_options)
  end
  global_memoize :dynamodb

  def aws_lambda
    Aws::Lambda::Client.new(aws_options)
  end
  global_memoize :aws_lambda

  def logs
    Aws::CloudWatchLogs::Client.new(aws_options)
  end
  global_memoize :logs

  def s3
    Aws::S3::Client.new(aws_options)
  end
  global_memoize :s3

  def s3_resource
    Aws::S3::Resource.new(aws_options)
  end
  global_memoize :s3_resource

  def sns
    Aws::SNS::Client.new(aws_options)
  end
  global_memoize :sns

  def sqs
    Aws::SQS::Client.new(aws_options)
  end
  global_memoize :sqs

  def sts
    Aws::STS::Client.new(aws_options)
  end
  global_memoize :sts

  def aws_options
    options = {
      retry_limit: 7, # default: 3
      retry_base_delay: 0.6 # default: 0.3
    }
    if ENV["JETS_DEBUG_AWS_SDK"]
      options[:log_level] = :debug
      options[:logger] = Logger.new($stdout)
    end
    # https://docs.aws.amazon.com/sdk-for-ruby/v3/developer-guide/debugging.html to enable http_wire_trace
    # See the HTTP headers and JSON responses. Super noisy.
    if ENV["JETS_DEBUG_AWS_SDK_HTTP_WIRE_TRACE"]
      options[:http_wire_trace] = true
    end
    options
  end
end
