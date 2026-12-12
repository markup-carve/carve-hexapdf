# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# The development suite measures the published 0.2 engine at an exact version.
#
# The pin and the gemspec floor are different claims: the floor is the oldest
# engine this gem works with, the pin is the engine the suite measures. They
# must still agree - a pin below the floor makes bundler unsatisfiable.
# `script/verify_engine_pin.rb` reads the pin back in CI.
#
# There is no committed Gemfile.lock. The rest of the bundle floats on purpose,
# and the `suite` job in `.github/workflows/engine-drift.yml` notices when it moves.
raise "CARVE_RB_PATH is unsupported by this published-engine bundle" if ENV["CARVE_RB_PATH"]

gem "carve-lang", "= 0.2.1"
