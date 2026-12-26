Rails.application.routes.draw do
  root "pages#index"
  resources :pages, only: %i[ index show edit ]
  get "http_info", to: "pages#http_info"
  get "dev" => "pages#index" if Rails.env.development?
  direct(:latest) { |options| route_for :page, 99, options }
end
