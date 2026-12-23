# [Jets 7](https://rubyonjets.com/)

Jets turns Ruby controllers and jobs into AWS Lambda functions. One Lambda
Function URL sends HTTP requests to the Ruby router. Jobs have separate
functions and event sources. The framework exports the app definition.
The Go CLI packages the app and deploys a CloudFormation stack for each
environment. Install the CLI separately to run `jets`.

### Try the release candidate

With Ruby 3.4 or 4.0 and Bundler installed, run these commands outside an
existing project. The CLI selects the matching prerelease framework gem.

    curl -fsSL https://rubyonjets.com/install.sh | sh
    export PATH="$HOME/.local/bin:$PATH"
    jets new orders --no-database
    cd orders
    jets --version
    jets routes

`jets new orders` creates an API app. Use `--mode job` to skip HTTP.
An API controller can return JSON, inline HTML or a plain ERB template.
For a web app with a frontend build, use [Jetway](https://jetway.run/).
When moving from HTML mode, review cookie authentication and explicitly
enable forgery protection on state-changing browser actions.

### CloudFront delivery

Set `config.cloudfront.enabled = true` to expose the app through a
public CloudFront distribution with an IAM-protected Function URL origin.
Set `config.cloudfront.domain` and `config.cloudfront.certificate_arn`
together for custom HTTPS. Use a matching certificate in `us-east-1`.
Omit `config.cloudfront.hosted_zone_id` for external DNS. Set it to
manage only the primary hostname in Route 53. Add other names with
`config.cloudfront.external_aliases = ["www.example.org"]`. Cover every
name with the certificate and point each external CNAME to the CloudFront
hostname from `jets info`.

All routes bypass the CloudFront cache. PUT and POST clients must send
the request body SHA-256 in `x-amz-content-sha256` for signed origins.

### Supply gems from a Lambda layer

The Go CLI can use a versioned layer you already maintain. List each
supplied native gem by name and attach the layer to every function.
Provide the exact locked versions for the app's Ruby series and x86_64
architecture. Jets downloads precompiled versions of the other native gems.

```ruby
layer = "arn:aws:lambda:us-west-2:123456789012:layer:custom-date:1"
config.lambda.layers = [layer]
config.lambda.layer_gems = {"date" => layer}
```

### Run the orders app locally

Open the [orders demo](https://github.com/rubyonjets/jets-demos/tree/main/orders)
in the separate Jets demos repository. It includes a Ruby API, an SQS
consumer and a scheduled job. With Ruby 3.4, the Jets gem and the Jets
CLI installed, run these commands from the demos repository root.

    cd orders
    bundle install
    bundle exec rspec
    jets routes

Direct Function URLs are public
by default. Set `config.function_url.auth_type = :aws_iam` inside the
application class before deploying to require signed requests.
Use a fresh environment for migration from Jets 5 or 6.
Jets 7 rejects API Gateway configuration, container images and
shared stacks. Use [Jetway](https://jetway.run/) to deploy an existing
Rails or Rack app as a container.

### Route an API request

Map `GET /orders/42` to a controller action in the shared web function.

config/routes.rb:

```ruby
Jets.application.routes.draw do
  get "orders/:id", to: "orders#show"
end
```

app/controllers/orders_controller.rb:

```ruby
class OrdersController < ApplicationController
  def show
    render json: {id: params[:id]}
  end
end
```

### Process messages and run a daily task

Each job method runs in its own Lambda function. The CLI creates a new
SQS queue and connects it to `handle`. The daily schedule invokes `digest`.

app/jobs/orders_job.rb:

```ruby
class OrdersJob < ApplicationJob
  sqs_event :generate_queue
  def handle
    event.fetch("Records").map { |record| record.fetch("messageId") }
  end

  rate "1 day"
  def digest
    "digest for #{event.fetch("time")}"
  end
end
```

### Handle S3 uploads

    jets generate job Upload --type s3 --bucket example-uploads

The generated job uses `s3_event "example-uploads"`
to receive object metadata. Choose an existing bucket in your app's AWS
account and region with EventBridge delivery enabled. Jets leaves the
bucket settings in place. The job can read the original event through
`event` or use `s3_objects` for the object key and size. For removals,
set `events: ["s3:ObjectRemoved:*"]` and check `s3_events` for the
operation and key. A deletion can omit the size.

Generate an EventBridge pattern with
`jets generate job Audit --type rule --name instance_stopping`.
Inspect the generated `rule_event` in the job file.
The rule matches events in the stack account and region. Live delivery
still needs verification.

### Add an SNS subscription

    jets generate job Messenger --type sns --name deliver
    bundle exec rspec

On deployment, Jets creates a standard topic, a subscription and permission
for that topic to invoke the handler. Add `--topic orders` to the generator
to use an existing topic in the deployment account and region. Keep
existing subscriptions in place until AWS delivery and cleanup are verified.

### Check the gem package

Run `script/check-package` from this Git checkout to build and unpack a
temporary copy of the gem. It checks the tracked framework files, the
internal engine, templates, README and license. No CLI ships in the gem.

## Earlier Jets tutorials

For Jets 7, see the [orders example](#run-the-orders-app-locally).

* [Introducing Jets: A Ruby Serverless Framework](https://blog.boltops.com/2018/08/18/introducing-jets-a-ruby-serverless-framework)
* [Official AWS Ruby Support for Jets](https://blog.boltops.com/2018/12/12/official-aws-ruby-support-for-jets-serverless-framework)
* [Build an API with Jets](https://blog.boltops.com/2019/01/13/build-an-api-service-with-jets-ruby-serverless-framework)
* [Serverless Ruby Cron Jobs Tutorial: Route53 Backup](https://blog.boltops.com/2019/01/03/serverless-ruby-cron-jobs-with-jets-route53-backup)
* [Serverless Slack Commands: Fun with AWS Image Recognition](https://blog.boltops.com/2021/02/02/serverless-slack-commands-with-ruby)
* [Toronto Serverless Presentation](https://blog.boltops.com/2018/09/25/toronto-serverless-presentation-jets-framework-on-aws-lambda)
* [Jets Image Uploads Tutorial with CarrierWave](https://blog.boltops.com/2018/12/13/jets-image-upload-carrierwave-tutorial-binary-support)
* [Jets Tutorial An Introductory CRUD App Part 1](https://blog.boltops.com/2018/09/07/jets-tutorial-crud-app-introduction-part-1)
* [Jets Tutorial Deploy to AWS Lambda Part 2](https://blog.boltops.com/2018/09/08/jets-tutorial-deploy-to-aws-lambda-part-2)
* [Jets Tutorial Debugging Logs Part 3](https://blog.boltops.com/2018/09/09/jets-tutorial-debugging-logs-part-3)
* [Jets Tutorial Background Jobs Part 4](https://blog.boltops.com/2018/09/10/jets-tutorial-background-jobs-part-4)
* [Jets Tutorial IAM Policies Part 5](https://blog.boltops.com/2018/09/11/jets-tutorial-iam-policies-part-5)
* [Jets Tutorial Function Properties Part 6](https://blog.boltops.com/2018/09/12/jets-tutorial-function-properties-part-6)
* [Jets Tutorial Extra Environments Part 7](https://blog.boltops.com/2018/09/13/jets-tutorial-extra-environments-part-7)
* [Jets Tutorial Different Environments Part 8](https://blog.boltops.com/2018/09/26/jets-tutorial-different-environments-part-8)
* [Jets Delete Tutorial](https://blog.boltops.com/2018/11/12/jets-tutorial-jets-delete)
