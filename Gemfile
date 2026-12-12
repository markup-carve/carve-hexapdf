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
# CARVE_RB_PATH swaps in a local carve-rb checkout. It is opt-in, because a
# sibling checkout that merely existed used to replace the pinned engine
# silently (markup-carve/jekyll-carve#3), and verify_engine_pin.rb refuses a run
# that used it.
#
# There is no committed Gemfile.lock. The rest of the bundle floats on purpose,
# and the `suite` job in `.github/workflows/engine-drift.yml` notices when it moves.
carve_rb = ENV["CARVE_RB_PATH"]
if carve_rb && !carve_rb.empty?
  raise "CARVE_RB_PATH=#{carve_rb} is not a directory" unless File.directory?(carve_rb)

  gem "carve-lang", path: File.expand_path(carve_rb)
else
  gem "carve-lang", git: "https://github.com/markup-carve/carve-rb", ref: "9fe48375e9d6fb0c5eac6be05876df31ad11948f"
end
