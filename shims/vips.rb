# `require "vips"` (the ruby-vips gem) for RuBEAM, on libvips' command-line tools
# (RuBEAM.Native.Vips): what Active Storage and image_processing do with images.
# An Image is a file and the operations to do on it, done when it's written or
# measured. Any other of the library's operations raises.
module Vips
  class Error < StandardError; end

  MAX_COORD = 10_000_000

  @untrusted = false
  @blocked = []

  # the loaders and savers libvips has no fuzzing for
  def self.block_untrusted(state)
    @untrusted = state
  end

  # A class of operations, "VipsForeignLoadOpenslide", or all below it
  def self.block(name, state)
    raise NotImplementedError, "Vips.block: only loaders (VipsForeignLoad…) can be blocked under RuBEAM, not #{name}" unless name.start_with?("VipsForeignLoad")
    raise NotImplementedError, "Vips.block(#{name.inspect}, false) after block_untrusted(true): RuBEAM can't allow one untrusted loader alone" if !state && @untrusted && !@blocked.include?(name)
    @blocked = state ? (@blocked + [name]).uniq : @blocked - [name]
  end

  # `ours`: it reads a file made here between two operations, in libvips' own
  # format, which block_untrusted blocks too
  def self.__tool(tool, *args, ours: false)
    status, out = __native__(:Vips, :run, tool, args.map(&:to_s), @untrusted && !ours)
    raise Error, "libvips' command-line tools aren't installed (#{tool}): install libvips, or libvips-tools on Debian" if status.nil?
    raise Error, out.strip unless status == 0
    out
  end

  # a name in brackets after a path is options to libvips, and one with a "-" first is an option
  def self.__path(path)
    path = path.to_s
    raise Error, "a path with [ or ] in it can't be given to libvips' tools: #{path}" if path.match?(/[\[\]]/)
    path.start_with?("-") ? "./#{path}" : path
  end

  # What reads the file ("pngload"); an error when nothing does, or it's blocked
  def self.__loader(path)
    loader = __tool("vipsheader", "-f", "vips-loader", __path(path)).strip
    return loader if @blocked.empty?

    # (a loader's class: "VipsForeignLoadNsgifFile (gifload), …")
    kind = __tool("vips", "-l", "VipsForeignLoad")[/(\w+) \(#{Regexp.escape(loader)}\)/, 1]
    raise Error, "VipsForeignLoad: #{loader} is blocked" if kind.nil? || @blocked.any? { |name| kind.start_with?(name) }
    loader
  end

  def self.version_string = __tool("vips", "--version").strip
  def self.version(part) = version_string[/\d+\.\d+\.\d+/].split(".")[part].to_i
  def self.at_least_libvips?(x, y) = ([version(0), version(1)] <=> [x, y]) >= 0

  # (of the library's own functions, those image_processing asks)
  def self.p2str(s) = s
  def self.vips_filename_get_filename(path) = path
  def self.vips_filename_get_options(_path) = ""
  def self.vips_foreign_find_load(_path) = "load"
  def self.vips_foreign_find_save(path) = vips_foreign_find_save_target(File.extname(path))

  def self.vips_foreign_find_save_target(suffix)
    Introspect::SAVERS.keys.find { |saver| Introspect::SUFFIXES[saver].include?(suffix.downcase) }
  end

  class Introspect
    SUFFIXES = {
      "jpegsave" => %w[.jpg .jpeg .jpe], "pngsave" => %w[.png], "webpsave" => %w[.webp], "gifsave" => %w[.gif],
      "tiffsave" => %w[.tif .tiff], "heifsave" => %w[.avif .heic .heif]
    }.freeze
    COMMON = %i[strip keep profile background page_height].freeze
    SAVERS = {
      "jpegsave" => COMMON + %i[Q optimize_coding interlace trellis_quant overshoot_deringing optimize_scans quant_table subsample_mode restart_interval],
      "pngsave" => COMMON + %i[compression interlace filter palette Q dither bitdepth effort],
      "webpsave" => COMMON + %i[Q lossless preset smart_subsample near_lossless alpha_q min_size kmin kmax effort target_size passes],
      "gifsave" => COMMON + %i[dither effort bitdepth interframe_maxerror reuse interlace],
      "tiffsave" => COMMON + %i[compression Q predictor tile tile_width tile_height pyramid bitdepth],
      "heifsave" => COMMON + %i[Q bitdepth lossless compression effort subsample_mode encoder]
    }.freeze
    LOADER = %i[page n access fail_on].freeze

    attr_reader :optional_input

    def self.get(name) = new(SAVERS[name] || LOADER)
    def initialize(names) = @optional_input = names.to_h { |n| [n.to_s, {}] }
  end

  class Target
    attr_reader :filename

    def self.new_to_file(path) = new(path)
    def initialize(filename) = @filename = filename
  end

  class Image
    # (`path` nil: an Image that isn't a file's, like image_processing's sharpening mask)
    def initialize(path, page = 0, steps = [])
      @path = path
      @page = page
      @steps = steps
    end

    def self.new_from_file(path, page: 0, **)
      Vips.__loader(path)
      new(path.to_s, page)
    end

    def self.new_from_array(_array, _scale = 1, _offset = 0) = new(nil)
    def self.thumbnail(path, width, **options) = new_from_file(path).thumbnail_image(width, **options)

    def thumbnail_image(width, **options) = with("thumbnail", "thumbnail_image", [width], options)
    def autorot = with("autorot", "autorot", [], {})
    def rot90 = with("rot", "rot", ["d90"], {})
    def rot180 = with("rot", "rot", ["d180"], {})
    def rot270 = with("rot", "rot", ["d270"], {})
    def flip(direction) = with("flip", "flip", [direction], {})
    def crop(left, top, width, height) = with("crop", "crop", [left, top, width, height], {})
    def extract_area(...) = crop(...)

    def width = get("width")
    def height = get("height")
    def size = [width, height]
    def bands = get("bands")
    def has_alpha? = [2, 4].include?(bands)

    # a field of the header
    def get(name)
      value = written { |path| Vips.__tool("vipsheader", "-f", name, Vips.__path(path), ours: path != @path) }.strip
      value.match?(/\A-?\d+\z/) ? value.to_i : value.match?(/\A-?\d+\.\d+\z/) ? value.to_f : value
    end

    def avg = written { |path| Vips.__tool("vips", "avg", source(path), ours: path != @path) }.to_f

    def write_to_file(path, **options) = save(path, File.extname(path), options)
    def write_to_target(target, suffix, **options) = save(target.filename, suffix, options)

    def method_missing(name, *) = raise(NotImplementedError, "Vips::Image##{name} isn't supported by RuBEAM: it runs libvips' command-line tools, for resizing, rotating, cropping and converting")
    def respond_to_missing?(_name, _private = false) = false

    private

    def with(first, later, args, options) = Image.new(@path, @page, @steps + [[first, later, args, options]])

    def source(path) = path == @path && @page != 0 ? "#{Vips.__path(path)}[page=#{@page}]" : Vips.__path(path)

    def save(path, suffix, options)
      saver = Vips.vips_foreign_find_save_target(suffix)
      raise Error, "VipsForeignSave: #{suffix.inspect} is not a known file format" if saver.nil?

      # (the tools choose by the suffix, which a target's path needn't have)
      Dir.mktmpdir("vips") do |dir|
        out = File.join(dir, "out#{suffix}")
        written(dir) { |from| Vips.__tool("vips", saver, source(from), out, *flags(options), ours: from != @path) }
        File.binwrite(path, File.binread(out))
      end
      nil
    end

    # yields a file with the operations done
    def written(dir = nil, &block)
      raise Error, "this image has no file" if @path.nil?
      return yield(@path) if @steps.empty?
      return Dir.mktmpdir("vips") { |made| written(made, &block) } if dir.nil?

      from = @path
      @steps.each_with_index do |(first, later, args, options), i|
        to = File.join(dir, "#{i}.v")
        if first == "thumbnail"
          # (from the file while it's untouched: libvips reads a big JPEG at a fraction of its size)
          options = options.reject { |k, _| k == :no_rotate } if i == 0 && !options[:no_rotate]
          Vips.__tool("vips", first, source(from), to, *args, *flags(options), ours: i > 0)
        else
          Vips.__tool("vips", later, source(from), to, *args, ours: i > 0)
        end
        from = to
      end
      yield from
    end

    def flags(options)
      options.flat_map do |name, value|
        flag = "--#{name.to_s.tr("_", "-")}"
        value == true ? [flag] : value == false || value.nil? ? [] : ["#{flag}=#{value}"]
      end
    end
  end
end

require "tmpdir"
