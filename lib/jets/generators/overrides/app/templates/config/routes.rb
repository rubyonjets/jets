Jets.application.routes.draw do
  root "jets/welcome#index"
  get "up" => "jets/health#show", as: :jets_health_check

  # Add application routes here, before the catch-all.
  # get "orders/:id", to: "orders#show"

  any "*catchall", to: "jets/public#show"
end
