# The sqlite3 gem on RuBEAM: its C extension (sqlite3_native) is replaced by
# RuBEAM.Native.SQLite (exqlite's NIF and the SQLite it bundles); the gem's
# own Ruby files (Database, Statement, Pragmas, ResultSet, errors) load on
# top of it, from the installed gem.
#
# Native state lives in the NIF's handles (and RuBEAM.Native.SQLite's table
# of flags per handle), so every copy of a Database or Statement, in any
# process, sees the same connection, cursor and done/closed state.
module SQLite3
  # the open flags (sqlite3.h's SQLITE_OPEN_*), defined by the C extension
  module Constants
    module Open
      READONLY = 0x00000001
      READWRITE = 0x00000002
      CREATE = 0x00000004
      DELETEONCLOSE = 0x00000008
      EXCLUSIVE = 0x00000010
      AUTOPROXY = 0x00000020
      URI = 0x00000040
      MEMORY = 0x00000080
      MAIN_DB = 0x00000100
      TEMP_DB = 0x00000200
      TRANSIENT_DB = 0x00000400
      MAIN_JOURNAL = 0x00000800
      TEMP_JOURNAL = 0x00001000
      SUBJOURNAL = 0x00002000
      SUPER_JOURNAL = 0x00004000
      MASTER_JOURNAL = 0x00004000
      NOMUTEX = 0x00008000
      FULLMUTEX = 0x00010000
      SHAREDCACHE = 0x00020000
      PRIVATECACHE = 0x00040000
      WAL = 0x00080000
    end
  end
end

require "sqlite3/constants"
require "sqlite3/errors"

module SQLite3
  # strings bound as BLOBs rather than TEXT
  class Blob < String
  end

  def self.sqlcipher? = false
  def self.libversion = __native__(:SQLite, :libversion)
  def self.threadsafe = 1
  def self.threadsafe? = true

  SQLITE_VERSION = __native__(:SQLite, :libversion)
  SQLITE_VERSION_NUMBER = __native__(:SQLite, :version_number)
  SQLITE_LOADED_VERSION = SQLITE_VERSION
  SQLITE_PACKAGED_LIBRARIES = true
  SQLITE_PRECOMPILED_LIBRARIES = false

  class Database
    def closed? = @__db.nil? || __native__(:SQLite, :closed, @__db)

    def close
      __native__(:SQLite, :close, @__db) unless @__db.nil?
      self
    end

    def total_changes = __native__(:SQLite, :total_changes, live_handle)
    def changes = __native__(:SQLite, :changes, live_handle)
    def last_insert_row_id = __native__(:SQLite, :last_insert_rowid, live_handle)
    def transaction_active? = __native__(:SQLite, :transaction_active, live_handle)
    def errmsg = __native__(:SQLite, :errmsg, live_handle)
    def errcode = 0
    def interrupt = __native__(:SQLite, :interrupt, live_handle)
    def busy_timeout=(ms)
      __native__(:SQLite, :busy_timeout, live_handle, ms)
    end
    def extended_result_codes=(_on)
    end
    def encoding = "UTF-8"
    def complete?(sql) = sql.strip.end_with?(";")

    # the NIF handle, for Statement
    def __handle = live_handle

    def busy_handler(*)
      raise NotImplementedError, "busy_handler with a Ruby block: use busy_timeout"
    end

    def trace(*)
      raise NotImplementedError, "SQLite3::Database#trace"
    end

    # SQLite can't call Ruby here. An application defines its functions as each
    # connection opens, and most queries use none, so it's one that does that
    # raises (RuBEAM.Native.SQLite.raise_error)
    def define_function(name, &) = define_function_with_flags(name, 0, &)

    def define_function_with_flags(name, _flags, &)
      __native__(:SQLite, :function_defined, name.to_s)
      self
    end

    def collation(*)
      raise NotImplementedError, "SQLite3::Database#collation"
    end

    def authorizer=(*)
      raise NotImplementedError, "SQLite3::Database#authorizer="
    end

    def enable_load_extension(_on)
      raise NotImplementedError, "SQLite3::Database#enable_load_extension"
    end

    private

    def open_v2(file, mode, _zvfs)
      @__db = __native__(:SQLite, :open, file, mode)
      @__filename = file
      nil
    end

    def open16(file) = open_v2(file, 6, nil)

    def live_handle
      raise SQLite3::Exception, "cannot use a closed database" if closed?
      @__db
    end

    def discard = close

    def disable_quirk_mode
    end

    def db_filename(_db_name)
      @__filename == ":memory:" || @__filename.to_s.empty? ? "" : File.expand_path(@__filename)
    end

    # the statements in sql run one after another, with no row results
    # (multi-statement SQL is schema loads and fixtures)
    def exec_batch(sql, _as_hash)
      __native__(:SQLite, :execute, live_handle, sql)
      []
    end
  end

  class Statement
    def close
      must_be_open!
      __native__(:SQLite, :finalize, @__db, @__stmt)
      @__closed = true
      self
    end

    def closed? = @__closed == true

    def step
      must_be_open!
      __native__(:SQLite, :step, @__db, @__stmt)
    end

    # (sqlite3 2.11 and later have these two in C)
    def to_a
      rows = []
      while (row = step)
        rows << row
      end
      rows
    end

    def done? = __native__(:SQLite, :done, @__stmt)

    def reset!
      must_be_open!
      __native__(:SQLite, :reset, @__stmt)
      self
    end

    def clear_bindings! = reset!

    def bind_param(key, value)
      must_be_open!
      value = __native__(:SQLite, :blob, value.to_s) if SQLite3::Blob === value
      __native__(:SQLite, :bind, @__stmt, key, value)
      self
    end

    def bind_parameter_count = __native__(:SQLite, :bind_parameter_count, @__stmt)

    def column_count = __native__(:SQLite, :columns, @__db, @__stmt).size
    def column_name(i) = __native__(:SQLite, :columns, @__db, @__stmt)[i]
    def column_decltype(_i) = nil
    def sql = @__sql
    def expanded_sql = @__sql
    # the NIF handle, for the Active Record adapter's native query
    def __stmt = @__stmt

    def named_params
      []
    end

    private

    # (the columns' names are read after the first step, which prepares the
    # statement again if the schema has changed)
    def to_a_hash
      rows = to_a
      return rows if rows.empty?

      names = columns
      rows.map { |row| names.zip(row).to_h }
    end

    def prepare(db, sql)
      @__db = db.__handle
      @__sql = sql
      @__stmt = __native__(:SQLite, :prepare, @__db, sql)
      @__closed = false
      ""
    end

    def column_decltype_downcased(_i) = nil
  end
end

require "sqlite3/database"
require "sqlite3/version"
require "sqlite3/version_info"
