# voile
SHOO's scrap library for D language.

<!-- [![GitHub tag](https://img.shields.io/github/tag/shoo/voile.svg?maxAge=86400)](#) -->
[![main](https://github.com/shoo/voile/actions/workflows/main.yml/badge.svg)](https://github.com/shoo/voile/actions/workflows/main.yml)
[![codecov](https://codecov.io/gh/shoo/voile/branch/main/graph/badge.svg)](https://codecov.io/gh/shoo/voile)
[![docs](https://img.shields.io/badge/docs-GitHub%20Pages-blue)](https://shoo.github.io/voile/)

# Instlation and Build

Voile is a github project, hosted at https://github.com/shoo/voile
To get and build it:

```sh
git clone https://github.com/shoo/voile.git
cd voile
dub build
```

Add to dub
```sh
git clone https://github.com/shoo/voile.git
dub add-path voile
```

Or, add dependencies with path on dub.json/dub.sdl
```json
{
  "dependencies": {
    "voile": {"path": "../voile", "version": "*" }
  }
}
```

# License
public domain
