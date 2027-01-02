class SupportingDocument
  module InsertBatch
    # Lookups (SEFAZ, OCR, public NFC-e) run per row before any transaction opens.
    # Rows only write once every row has passed, inside one transaction.
    def insert_batch(organization:, account:, documents:, batch_caption: nil)
      normalized_batch_caption = batch_caption.to_s.strip.presence
      if normalized_batch_caption && normalized_batch_caption.length > SupportingDocument::CONTEXT_CAPTION_MAX
        return [ [], SupportingDocument::CONTEXT_CAPTION_LENGTH ]
      end

      pending = []
      Array(documents).each do |raw|
        item = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h
        item = item.symbolize_keys
        file = item[:file]
        filename = file.respond_to?(:original_filename) ? file.original_filename.to_s : "arquivo"
        if item[:amount].to_s.strip.empty? || item[:date].to_s.strip.empty? || item[:payee].to_s.strip.empty?
          return [ [], "#{filename} #{BATCH_MISSING}" ]
        end

        effective_caption = item[:context_caption].to_s.strip.presence || normalized_batch_caption

        photo, xml = slot_uploads(file, item[:photo], item[:xml])
        doc = new(organization: organization, account: account)
        doc.defer_persist = true
        doc.submit(
          kind: item[:kind],
          amount: item[:amount],
          date: item[:date],
          payee: item[:payee],
          observation: item[:observation],
          context_caption: effective_caption,
          intake_channel: SupportingDocument::CHANNEL_WEB,
          photo: photo,
          xml: xml,
          chave: item[:chave],
          triage_status: item[:triage_status],
          skip_photo_extract: true
        )
        return [ [], doc.errors[:base].first ] unless doc.errors.empty?

        pending << doc
      end

      inserted = []
      transaction do
        pending.each do |doc|
          doc.commit_deferred!
          inserted << doc
        end
      end
      [ inserted, nil ]
    end
  end
end
