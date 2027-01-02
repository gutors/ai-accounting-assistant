class SupportingDocument
  module VisionFallback
    def apply_vision_fallback(
      extract_source:,
      incoming_photo: nil,
      skip_photo_extract:,
      identified_delivered:,
      public_fields:,
      photo_fields:,
      recibo_fields:,
      infer_from_photo:,
      next_kind:,
      next_chave:,
      consulted_chave:,
      next_cents:,
      next_on:,
      next_payee:,
      parsed_nfe:,
      identified_xml:,
      identified_resumo:
    )
      unchanged = {
        kind: next_kind,
        chave: next_chave,
        cents: next_cents,
        on: next_on,
        payee: next_payee,
        parsed_nfe: parsed_nfe,
        identified_xml: identified_xml,
        identified_resumo: identified_resumo,
        vision_used: false
      }
      source = extract_source || (incoming_photo ? { bytes: read_bytes(incoming_photo), filename: filename_of(incoming_photo) } : nil)
      return unchanged unless should_run_vision?(
        extract_source: source,
        skip_photo_extract: skip_photo_extract,
        identified_delivered: identified_delivered,
        public_fields: public_fields,
        photo_fields: photo_fields,
        recibo_fields: recibo_fields,
        next_cents: next_cents,
        next_on: next_on,
        next_payee: next_payee
      )

      result = read_vision_safely(source)
      return unchanged unless result.is_a?(VisionDocumentReader::Result)

      vision_chave = forty_four_digits(result.chave)
      resolved_kind = resolve_vision_kind(
        infer_from_photo: infer_from_photo,
        current_kind: next_kind,
        current_chave: next_chave,
        vision_kind: result.kind,
        vision_chave: vision_chave
      )

      if vision_chave.present? && next_chave.blank? && vision_chave != consulted_chave
        escalated = escalate_vision_chave(vision_chave)
        if escalated
          return unchanged.merge(
            kind: "nota_fiscal",
            chave: vision_chave,
            cents: escalated[:cents],
            on: escalated[:on],
            payee: escalated[:payee],
            parsed_nfe: escalated[:parsed_nfe],
            identified_xml: escalated[:identified_xml],
            identified_resumo: escalated[:identified_resumo]
          )
        end
        next_chave = vision_chave
      end

      self.triage_status = "pix_proof" if result.pix_proof == true

      merged_cents = next_cents
      merged_on = next_on
      merged_payee = next_payee
      vision_used = false

      if (merged_cents.nil? || merged_cents == 0) && result.amount_cents.is_a?(Integer) && result.amount_cents.positive?
        merged_cents = result.amount_cents
        vision_used = true
      end
      if merged_on.nil? && result.document_on.present?
        merged_on = result.document_on
        vision_used = true
      end
      if merged_payee.blank? && result.payee.present?
        merged_payee = result.payee
        vision_used = true
      end

      {
        kind: resolved_kind,
        chave: resolved_kind == "recibo" ? nil : next_chave,
        cents: merged_cents,
        on: merged_on,
        payee: merged_payee,
        parsed_nfe: parsed_nfe,
        identified_xml: identified_xml,
        identified_resumo: identified_resumo,
        vision_used: vision_used
      }
    end

    private

    def should_run_vision?(
      extract_source:,
      skip_photo_extract:,
      identified_delivered:,
      public_fields:,
      photo_fields:,
      recibo_fields:,
      next_cents:,
      next_on:,
      next_payee:
    )
      return false unless preview_only
      return false if skip_photo_extract || persisted? || extract_source.nil?
      return false if identified_delivered || public_fields.present? || photo_fields.present? || recibo_fields.present?

      true
    end

    def read_vision_safely(extract_source)
      VisionDocumentReader.current.read(
        bytes: extract_source[:bytes],
        filename: extract_source[:filename]
      )
    rescue StandardError => e
      Rails.logger.info("vision_document_reader error=#{e.class}")
      VisionDocumentReader::Miss.new
    end

    def resolve_vision_kind(infer_from_photo:, current_kind:, current_chave:, vision_kind:, vision_chave:)
      return "nota_fiscal" if current_chave.present? || vision_chave.present?
      return vision_kind if infer_from_photo && %w[nota_fiscal recibo].include?(vision_kind)

      current_kind
    end

    def escalate_vision_chave(vision_chave)
      case consult_identified(vision_chave)
      in SefazConsulta::Xml => consulta_xml
        parsed = AuthorizedNfe.parse(consulta_xml.bytes)
        return unless parsed

        {
          cents: parsed.amount_cents,
          on: parsed.document_on,
          payee: parsed.payee,
          parsed_nfe: parsed,
          identified_xml: consulta_xml.bytes,
          identified_resumo: nil
        }
      in SefazConsulta::Resumo => resumo
        {
          cents: resumo.amount_cents,
          on: resumo.document_on,
          payee: resumo.payee,
          parsed_nfe: nil,
          identified_xml: nil,
          identified_resumo: resumo
        }
      else
        nil
      end
    end
  end
end
