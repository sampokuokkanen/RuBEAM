Rails.application.routes.draw { get "/posts/:id", to: "posts#show", as: :post }
