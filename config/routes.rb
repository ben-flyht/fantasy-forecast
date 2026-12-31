Rails.application.routes.draw do
  mount Lookbook::Engine, at: "/lookbook" if Rails.env.development?

  # The front page introduces the three things this site does and shows a little of
  # each, so somebody arriving from a search meets answers rather than a menu.
  root "home#show"

  # The rankings in full, with every filter. They used to be the front page, which
  # left nowhere to say what the site was for.
  get "rankings", to: "players#index", as: :rankings

  POSITIONS = /goalkeepers|defenders|midfielders|forwards/

  # SEO-friendly forecast URLs. Two horizons: all the football that remains, or
  # one week of it.
  get "season/:position", to: "players#index", as: :season_position,
      defaults: { horizon: "season" }, constraints: { position: POSITIONS }

  get "gameweeks/:gameweek/:position", to: "players#index", as: :gameweek_position,
      constraints: { gameweek: /\d+/, position: POSITIONS }

  # The run of fixtures a transfer is actually made over. No number in the address:
  # how far it looks is Horizon::WINDOW's business, and moving it should not move the
  # page.
  get "upcoming/:position", to: "players#index", as: :upcoming_position,
      defaults: { horizon: "upcoming" }, constraints: { position: POSITIONS }

  # The season used to be spelled as though it were a gameweek.
  get "gameweeks/ros/:position", to: redirect("/season/%{position}", status: 301),
      constraints: { position: POSITIONS }

  # The armband, which is the one decision every manager makes every single week.
  # No horizon: you captain a player for a gameweek or you do not captain him.
  get "captain", to: "captains#show", as: :captain

  get "play", to: "packs#latest", as: :pack_landing
  post "play/sign-in", to: "pack_sign_ins#create", as: :pack_sign_ins
  get "play/sign-in/:token", to: "pack_sign_ins#show", as: :pack_sign_in, constraints: { token: %r{[^/]+} }
  # The token travels in the body: Google Analytics reports every form's address.
  post "play/sign-in/confirm", to: "pack_sign_ins#confirm", as: :confirm_pack_sign_in
  delete "play/sign-out", to: "pack_sign_ins#destroy", as: :pack_sign_out
  get "play/profile", to: "pack_profiles#edit", as: :pack_profile
  patch "play/profile", to: "pack_profiles#update"
  post "play/gameweeks/:gameweek/picks", to: "pack_picks#create", as: :weekly_pack_picks, constraints: { gameweek: /\d+/ }
  get "play/gameweeks/:gameweek", to: "packs#weekly", as: :weekly_pack, constraints: { gameweek: /\d+/ }
  get "play/leaderboard/gameweeks", to: "packs#leaderboard", as: :pack_current_leaderboard
  get "play/leaderboard/gameweeks/:gameweek", to: "packs#leaderboard", as: :pack_leaderboard, constraints: { gameweek: /\d+/ }
  get "play/leaderboard/seasons", to: "packs#season", as: :pack_season_leaderboard
  get "play/leaderboard/seasons/accuracy", to: "packs#season", defaults: { board: "accuracy" }, as: :pack_season_accuracy_leaderboard
  get "pack/gw:gameweek/leaderboard", to: redirect("/play/leaderboard/gameweeks/%{gameweek}"), constraints: { gameweek: /\d+/ }
  get "pack(/*rest)", to: redirect { |params, _| [ "/play", params[:rest]&.sub(/\Agw(\d+)/, 'gameweeks/\1') ].compact.join("/") },
                     format: false

  # Him or him: the question a manager asks when he has already narrowed it to
  # two, with an address of its own so it can be found by asking it.
  #
  # Also these two or those two, spelled "a-and-b-vs-c-and-d", for the manager with two
  # free transfers who is choosing between two moves rather than two players. The shape
  # below already allows it, since a side is only ever letters, digits and hyphens;
  # Comparison is what refuses an address naming half the league.
  #
  # A side may be empty while a comparison is still being built — "a-and-b-vs-" — so the
  # address can keep up with the builder a player at a time; Comparison draws the answer
  # only once both sides have somebody. No dots: a card asked for as .png stays a card
  # rather than becoming another player.
  PAIR = /[a-z0-9\-]*-vs-[a-z0-9\-]*/

  get "compare", to: "comparisons#index", as: :comparisons

  # Who you might mean, from the few letters you have typed. Declared before the pair
  # so it is never mistaken for one, though the constraint below would refuse it
  # anyway: a pair has "-vs-" in it and this does not.
  get "compare/search", to: "comparisons#search", as: :comparison_search

  get "compare/:pair", to: "comparisons#show", as: :comparison, constraints: { pair: PAIR }

  # Redirect old /players path to root
  get "players", to: redirect("/", status: 301)

  # Player detail page
  resources :players, only: [ :show ]

  # The best fifteen £100.0m buys. Two horizons, the same as the rankings.
  #
  # The squad, because that is what it is: fifteen players, not eleven, and not a
  # recommendation to play a chip. It was called the wildcard, which told managers to
  # spend something we were not advising them to spend, and it was called the best XI,
  # which is not what fifteen players are.
  get "squad", to: "squads#show", as: :squad, defaults: { horizon: "gameweek" }
  get "squad/upcoming", to: "squads#show", as: :upcoming_squad, defaults: { horizon: "upcoming" }
  get "squad/season", to: "squads#show", as: :season_squad, defaults: { horizon: "season" }

  # Dynamic robots.txt based on environment
  get "robots.txt", to: "application#robots", defaults: { format: "text" }

  # Dynamic sitemap.xml
  get "sitemap.xml", to: "application#sitemap", defaults: { format: "xml" }

  # Legal pages with SEO-friendly URLs
  get "privacy-policy", to: "pages#privacy_policy", as: :privacy_policy
  get "terms-of-service", to: "pages#terms_of_service", as: :terms_of_service
  get "cookie-policy", to: "pages#cookie_policy", as: :cookie_policy
  get "contact-us", to: "pages#contact_us", as: :contact_us

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
end
