# Development

## Setup and maintenance

```sh
bundle install
bundle exec rake test
```

### Which engine you are testing against

Until `carve-lang` 0.2.1 is published, `Gemfile` pins its release-preparation commit:

```sh
bundle exec ruby script/verify_engine_pin.rb
# carve-lang 0.2.1 from the pinned carve-rb commit
```

The gemspec range is `>= 0.2.1, < 0.3.0`.

CI runs that before the suite and refuses when the Gemfile, the resolved bundle
and the loaded library disagree. To develop against a local carve-rb checkout,
point `CARVE_RB_PATH` at it - it has to be set on purpose, so the surprising
resolution is the one you asked for:

```sh
CARVE_RB_PATH=../carve-rb bundle install
```

An installed copy of this gem resolves differently, through the range
`carve-hexapdf.gemspec` declares - today `>= 0.2.1, < 0.3.0`. The two can
differ, and the difference is not academic: this gem
reads an AST whose node vocabulary was renamed once already inside 0.1.
`test/engine_floor_test.rb` asks whether the engine under `bundle exec rake
test` still publishes the vocabulary the renderer maps, and
`script/consumer_engine_probe.rb` asks the same of an actual `gem install` -
daily in `Engine drift`, and again before every release.

There is no committed `Gemfile.lock`: the suite pins the engine, while the
other development dependencies float and the scheduled drift job tests them.
