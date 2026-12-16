import Config

# exqlite's NIF (and the SQLite amalgamation it bundles) is compiled from the
# Hex package's source here, not downloaded prebuilt
config :exqlite, force_build: true
