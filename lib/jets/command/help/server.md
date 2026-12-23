Run an API project locally without deploying to AWS.

For a job-only project, use `jets console` or `jets runner` to call a job.
The web server does not poll SQS.

## Examples

    jets server

Open http://localhost:8888 in your browser. Stop the server with Ctrl+C.
To use another port on the same machine, specify the address and port.

    jets server -b 127.0.0.1 -p 9000
