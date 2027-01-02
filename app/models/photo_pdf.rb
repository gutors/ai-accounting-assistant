require "open3"
require "tmpdir"

module PhotoPdf
  class << self
    attr_writer :binary, :text_binary

    def binary
      @binary || "pdftoppm"
    end

    def text_binary
      @text_binary || "pdftotext"
    end

    def reset!
      @binary = nil
      @text_binary = nil
    end

    def pdf?(bytes)
      bytes.to_s.byteslice(0, 4) == "%PDF"
    end

    def text(bytes)
      return unless pdf?(bytes)
      return "" if bytes.blank?

      Dir.mktmpdir("photo-pdf-text-") do |dir|
        input = File.join(dir, "input.pdf")
        File.binwrite(input, bytes)
        out, _err, status = Open3.capture3(text_binary, "-layout", "-enc", "UTF-8", input, "-")
        status.success? ? out.to_s : ""
      end
    rescue Errno::ENOENT, Errno::EACCES
      ""
    end

    def png_pages(bytes, max_pages: nil)
      return unless pdf?(bytes)
      return [] if bytes.blank?

      Dir.mktmpdir("photo-pdf-") do |dir|
        input = File.join(dir, "input.pdf")
        prefix = File.join(dir, "page")
        File.binwrite(input, bytes)
        args = [ "-png", "-r", "150" ]
        args.push("-f", "1", "-l", max_pages.to_s) if max_pages.is_a?(Integer) && max_pages.positive?
        _out, _err, status = Open3.capture3(binary, *args, input, prefix)
        return [] unless status.success?

        Dir.glob(File.join(dir, "page-*.png")).sort_by { |path|
          path[/-(\d+)\.png\z/, 1].to_i
        }.map { |path| File.binread(path) }
      end
    rescue Errno::ENOENT, Errno::EACCES
      []
    end
  end
end
