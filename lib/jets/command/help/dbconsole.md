Open the local database client for the selected environment.
Install the client on your PATH and check config/database.yml first.

    jets dbconsole -e development
    jets db -e test --database reports

Use --database or --db for a named configuration. With SQLite, you
can choose a display mode and show column headers.

    jets db -e test --db local --mode column --header

By default, Jets leaves authentication to the client. With PostgreSQL,
MySQL or SQL Server, -p passes the configured password in the client's
environment. For Oracle, omit -p and use the SQL*Plus password prompt.
