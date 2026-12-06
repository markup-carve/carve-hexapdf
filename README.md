# carve-hexapdf

[![CI](https://img.shields.io/github/actions/workflow/status/markup-carve/carve-hexapdf/ci.yml?branch=main&label=CI)](https://github.com/markup-carve/carve-hexapdf/actions/workflows/ci.yml)
[![Gem](https://img.shields.io/gem/v/carve-hexapdf)](https://rubygems.org/gems/carve-hexapdf)
[![License](https://img.shields.io/github/license/markup-carve/carve-hexapdf)](LICENSE)

Ruby PDF renderer for Carve 0.2 documents. It reads the 0.2 tree from the published `carve-lang` gem and uses the HexaPDF composition engine. See the [Carve documentation](https://markup-carve.github.io/carve/).

## Install

```sh
gem install carve-hexapdf
```

## Usage

```ruby
require "carve/hexapdf"
Carve::Hexapdf.render_file("# Hello", "hello.pdf")
```

## Documentation

- [Carve documentation](https://markup-carve.github.io/carve/)
- [Guide](docs/guide.md)
- [Documentation index](docs/README.md)
- [Contributing and development](docs/development.md)

## License

[MIT](LICENSE). HexaPDF has separate licensing terms; see the [guide](docs/guide.md#licensing).
