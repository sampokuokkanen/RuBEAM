Rails.application.routes.draw do
  # (what an app has besides the pages here: they're drawn first, so a page's route isn't the first tried)
  12.times do |i|
    resources :"things#{i}", controller: "things", only: [:index, :show, :create, :update, :destroy] do
      resources :parts, controller: "things", only: [:index, :show, :create, :update, :destroy]
      member { get :preview, action: :show }
      collection { get :search, action: :index }
    end
  end
  namespace :admin do
    resources :orders, only: [:index, :show] do
      resources :lines, controller: "orders", only: [:index, :show]
    end
  end
  resources :shops, only: [:index, :show] do
    resources :products, only: [:index, :show] do
      get :data, on: :member
      resources :reviews, controller: "things", only: [:index, :show]
    end
  end
  scope "(:locale)", locale: /en|ja/ do
    resources :guides, only: [:index, :show]
  end
  get "/about", to: "things#index", as: :about
  root "shops#index"
end
