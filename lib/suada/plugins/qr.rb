# frozen_string_literal: true

require "rqrcode_core"

Suada.plugin "qr" do |plugin|
  plugin.supports(*Suada::Plugins::STANDARD)
  plugin.fence "qr" do |code, ctx|
    text = code.source.chomp
    raise ArgumentError, "QR code is empty or exceeds 2,048 bytes" unless text.bytesize.between?(1, 2048)
    modules = RQRCodeCore::QRCode.new(text, level: :m).modules
    side = modules.size + 8
    path = modules.each_with_index.flat_map do |row, y|
      row.each_index.filter_map { |x| "M#{x + 4} #{y + 4}h1v1h-1z" if row[x] }
    end.join
    image = %(<svg xmlns="http://www.w3.org/2000/svg" width="#{side * 5}" height="#{side * 5}" viewBox="0 0 #{side} #{side}" shape-rendering="crispEdges"><rect width="100%" height="100%" fill="white"/><path d="#{path}"/></svg>)
    ctx.image(image, alt: code.attrs.fetch(:alt, text))
  end
end
