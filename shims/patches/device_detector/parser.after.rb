# RuBEAM: the parsed files, 18,000 regexps, are read by every process where they are (RuBEAM.Native.Memo), not copied
# to each that asks; and what's set in a file's hash inside `each` was lost, as those are copies.
class DeviceDetector
  class Parser
    private

    def regexes_for(file_paths)
      found = __native__(:Memo, :get_shared, :device_detector, file_paths)
      return found unless :__missing__ == found

      # (by a process of its own: a request may use only so much memory)
      Thread.new do
        __native__(:Memo, :put_shared, :device_detector, file_paths, parse_all(file_paths))
        nil
      end.value
      found = __native__(:Memo, :get_shared, :device_detector, file_paths)
      # (a memo that's full keeps nothing more)
      :__missing__ == found ? parse_all(file_paths) : found
    end

    def parse_all(file_paths) = load_regexes(file_paths).flat_map { |path, regex| parse_regexes(path, regex) }

    def parse_regexes(path, raw_regexes)
      raw_regexes.map do |meta|
        raise "invalid device spec: #{meta.inspect}" unless meta[:regex].is_a? String

        meta = meta.merge(regex: build_regex(meta[:regex]), path: path)
        meta.key?(:versions) ? meta.merge(versions: meta[:versions].map { |v| v.merge(regex: build_regex(v[:regex])) }) : meta
      end
    end
  end
end
