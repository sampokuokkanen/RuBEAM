# RuBEAM: a model that `each` hands to its block is a copy, so what the gem sets in it was lost: made anew
class DeviceDetector
  class Device
    private

    def parse_regexes(path, raw_regexes)
      raw_regexes.map do |brand, meta|
        raise "invalid device spec: #{meta.inspect}" unless meta[:regex].is_a? String

        meta = meta.merge(regex: build_regex(meta[:regex]), path: path)
        next meta unless meta.key?(:models)

        meta.merge(models: meta[:models].map do |model|
          raise "invalid model spec: #{model.inspect}" unless model[:regex].is_a? String

          model.merge(regex: build_regex(model[:regex]), brand: model[:brand] || brand.to_s)
        end)
      end
    end
  end
end
