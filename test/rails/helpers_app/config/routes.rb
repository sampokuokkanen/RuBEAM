Rails.application.routes.draw do
  resources(:shops) { resources :books }
  get "/about", to: "pages#about", as: :about
end
