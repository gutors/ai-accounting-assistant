class SupportingDocument
  module FileChecks
    private

    def read_bytes(file)
      if file.respond_to?(:rewind)
        file.rewind
        data = file.read
        file.rewind
        data
      else
        File.binread(file.path)
      end
    end

    def uploaded?(file)
      file.present? && filename_of(file).present?
    end

    def filename_of(file)
      if file.respond_to?(:original_filename)
        file.original_filename.to_s
      elsif file.respond_to?(:filename)
        file.filename.to_s
      else
        File.basename(file.path)
      end
    end

    def photo_ext?(file)
      PHOTO_EXT.include?(File.extname(filename_of(file)).downcase)
    end

    def xml_ext?(file)
      File.extname(filename_of(file)).downcase == ".xml"
    end

    def oversized?(file)
      size = if file.respond_to?(:size) && file.size
        file.size
      else
        bytes = if file.respond_to?(:rewind)
          file.rewind
          data = file.read
          file.rewind
          data
        else
          File.binread(file.path)
        end
        bytes.bytesize
      end
      size > MAX_BYTES
    end

    def photo_source_for_extract(incoming_photo, next_kind)
      if !persisted? && incoming_photo
        { bytes: read_bytes(incoming_photo), filename: filename_of(incoming_photo) }
      elsif persisted? && kind.to_s == "recibo" && next_kind == "nota_fiscal"
        if incoming_photo
          { bytes: read_bytes(incoming_photo), filename: filename_of(incoming_photo) }
        elsif photo.attached?
          { bytes: photo.download, filename: photo.filename.to_s }
        end
      end
    end

    def forty_four_digits(value)
      digits = value.to_s.gsub(/\D/, "")
      digits if digits.length == 44
    end

    def complete_triple?(amount_cents, document_on, payee)
      amount_cents.is_a?(Integer) && amount_cents.positive? && document_on.present? && payee.present?
    end

    def parse_document_on(value)
      return value if value.is_a?(Date)

      Date.iso8601(value.to_s)
    rescue ArgumentError, Date::Error
      nil
    end
  end
end
