# The bench app for comparing servers (servers.sh): its pages, one that waits
# and one that computes.
require_relative "app"

class WorkController < ActionController::Base
  # 50 ms of waiting, as for another service
  def wait
    sleep 0.05
    render plain: "waited"
  end

  # 200 ms of computing: by the clock, so it's as long on every server
  def busy
    till = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 0.2
    n = 0
    n += 1 while Process.clock_gettime(Process::CLOCK_MONOTONIC) < till
    render plain: "computed"
  end
end

ROUTES.draw do
  resources :posts, only: [:index, :show]
  get "/wait", to: "work#wait"
  get "/busy", to: "work#busy"
end
