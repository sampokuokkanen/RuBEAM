
# corundum: strings carry no encoding tag, so bytes read from a binary file
# that happen to be valid UTF-8 count as characters; the check is a byte count
module TZInfo
  module DataSources
    class ZoneinfoReader
      private

      def check_read(file, bytes)
        result = file.read(bytes)

        unless result && result.bytesize == bytes
          raise InvalidZoneinfoFile, "Expected #{bytes} bytes reading '#{file.path}', but got #{result ? result.bytesize : 0} bytes"
        end

        result
      end
    end
  end
end
