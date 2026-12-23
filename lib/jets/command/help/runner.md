## Run a Ruby expression in your app

    jets runner 'puts Jets.env'
    jets runner -e test 'puts args.first' example

## Run a script

    jets runner script.rb example
    jets runner file://script.rb example
    echo 'puts ARGV.first' | jets runner - example

Read arguments with ARGV in a file or on standard input. Paths are
relative to the project root.
