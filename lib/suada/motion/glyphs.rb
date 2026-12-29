# frozen_string_literal: true

module Suada
  module Motion
    module Glyphs
      COLUMNS = /\A\d+:\d+(?:-\d+)?(?:\s+\d+:\d+(?:-\d+)?)*\z/
      module_function

      def render(code, frame, path, part)
        text = code.text
        clusters = text.grapheme_clusters
        if clusters.size > 2000
          raise BuildError.for_frame(frame, path, :motion, part.line, "code block exceeds 2000 characters", "split the code into smaller blocks")
        end
        # @type var marks: Hash[Integer, String]
        marks = {}
        part.attrs.each do |name, value|
          next unless name.to_s.start_with?("mark-")

          tone = name.to_s.delete_prefix("mark-")
          positions(text, clusters, value).each do |index|
            raise ArgumentError, "overlapping markers at character #{index + 1}" if marks[index] && marks[index] != tone
            marks[index] = tone
          end
        rescue ArgumentError => e
          raise BuildError.for_frame(frame, path, :motion, part.line, "#{name} #{e.message}", "specify a unique substring or a line:column range")
        end
        render_tokens(code, clusters, marks, part.attrs.fetch(:wipe, "").split, part.attrs.keys.intersect?(%i[focus lines diff compare]))
      end

      def render_text(span)
        # A cluster can cross inline formatting. Emit it where it starts and consume the continuation.
        clusters = span.text.grapheme_clusters
        index = consumed = 0
        nested = span.css("[data-k]").any?
        span.xpath(".//text()").each do |node|
          owned = !nested || node.ancestors.find { |parent| parent.key?("data-k") }&.[]("data-k") == span["data-k"]
          owned &&= node.ancestors.first&.name != "rp"
          length = node.text.bytesize
          body = +""
          while consumed < length
            cluster = clusters.fetch(index)
            body << %(<span class="suada-g" data-i="#{index}">#{CGI.escapeHTML(cluster)}</span>) if owned
            consumed += cluster.bytesize
            index += 1
          end
          consumed -= length
          node.replace(body) if owned
        end
      end

      def render_tokens(code, clusters, marks, wipe, linewise)
        # @type var tokens: Array[[String?, Integer]]
        tokens = code.children.filter_map do |node|
          length = node.text.bytesize
          [node["class"], length] if length.positive?
        end
        token = 0
        remaining = tokens.first&.last || 0
        pieces = clusters.map.with_index do |cluster, index|
          offset = 0
          # @type var parts: Array[[Integer, String]]
          parts = []
          while offset < cluster.bytesize
            length = [remaining, cluster.bytesize - offset].min
            parts << [token, CGI.escapeHTML(cluster.byteslice(offset, length).to_s)]
            offset += length
            remaining -= length
            if remaining.zero?
              token += 1
              remaining = tokens[token]&.last || 0
            end
          end

          group, body = parts.fetch(0)
          if parts.size > 1
            # A lexer boundary can fall inside a grapheme. Keep both styles inside one moving span.
            group = nil
            body = parts.map { |id, html| token_span(tokens.fetch(id).first, html) }.join
          end
          unless cluster == "\n"
            tone = marks[index]
            mark = tone ? %( data-mark="#{tone}") : ""
            mark += ' data-mark-in="wipe"' if wipe.include?(tone)
            body = %(<span class="suada-g" data-i="#{index}"#{mark}>#{body}</span>)
          end
          group = nil if linewise && cluster == "\n"
          [group, body]
        end
        code.inner_html = pieces.chunk_while { |left, right| left.first == right.first }.map do |run|
          group = run.fetch(0).first
          token_span(group && tokens.fetch(group).first, run.map(&:last).join)
        end.join
      end

      def token_span(style, html)
        style ? %(<span class="#{CGI.escapeHTML(style)}">#{html}</span>) : html
      end

      def positions(text, clusters, spec)
        offsets = [0]
        clusters.each_with_index { |cluster, index| offsets << (index + 1) if cluster == "\n" }
        offsets << (clusters.size + 1)
        if COLUMNS.match?(spec)
          return spec.split.flat_map do |range|
            coordinates = range.split(/[:-]/).map(&:to_i)
            row = coordinates.fetch(0)
            first = coordinates.fetch(1)
            last = coordinates.fetch(2, first)
            unless row.between?(1, offsets.size - 1) && first.between?(1, last) && last < offsets[row] - offsets[row - 1]
              raise ArgumentError, "'#{range}' is out of range"
            end
            (first..last).map { |col| offsets[row - 1] + col - 1 }
          end
        end

        boundary = 0
        ends = clusters.map { |cluster| boundary += cluster.size }
        # @type var hits: Array[Integer]
        hits = []
        start = 0
        while (i = text.index(spec, start))
          hits << i
          start = i + 1
        end
        raise ArgumentError, "'#{spec}' does not occur" if hits.empty?
        if hits.size > 1
          locations = hits.map do |i|
            index = ends.bsearch_index { |finish| finish > i } || clusters.size
            row = offsets.bsearch_index { |offset| offset > index } || (offsets.size - 1)
            "#{row}:#{index - offsets[row - 1] + 1}"
          end
          raise ArgumentError, "'#{spec}' occurs #{hits.size} times (at #{locations.join(', ')})"
        end
        start = hits.fetch(0)
        first = ends.bsearch_index { |finish| finish > start } || clusters.size
        last = ends.bsearch_index { |finish| finish >= start + spec.size } || clusters.size
        first..last
      end

      def assign(blocks, previous, origins, frame, path)
        # Each old block can supply continuity once. Named, identical, then same-slot matches take priority.
        available = previous.dup
        # @type var matched: Hash[_Node, _Node]
        matched = {}
        [:key, :text, :slot].each do |group|
          blocks.each do |block|
            next if matched.key?(block)
            next if group != :key && origins.key?(block)
            signature = block_group(block, group)
            next unless signature
            i = available.index { |old| block_group(old, group) == signature }
            matched[block] = available.delete_at(i) if i
          end
        end

        blocks.each_with_index do |block, index|
          previous_block = matched[block]
          clusters = block.text.grapheme_clusters
          previous_clusters = previous_block&.text&.grapheme_clusters
          # @type var inherited: indices
          inherited = previous_clusters ? align(previous_clusters, clusters) : {}
          from = origins[block]
          if from && !from.key?("data-suada-glyphs") && !(block["data-morph"] == "text" && from["data-morph"] == "text")
            raise BuildError.for_frame(frame, path, :motion, block["data-suada-line"].to_i,
                                       "from='#{block["data-from"]}' does not name a glyph block", "choose a code block with the glyphs attribute")
          end
          origin_clusters = from&.text&.grapheme_clusters
          derived = origin_clusters ? align(origin_clusters, clusters) : nil
          flow = block.key?("data-suada-flow")
          basis = origin_clusters || previous_clusters
          # @type var between: indices
          between = flow && basis ? replacements(derived || inherited, basis.size, clusters.size) : {}
          old_keys = glyph_keys(previous_block)
          source_keys = from ? glyph_keys(from) : old_keys
          prefix = "#{frame.source.number}.#{frame.step.number}.#{index + 1}"
          block["data-plate-key"] = previous_block&.[]("data-plate-key") || "~p#{prefix}" unless block["data-k"]
          glyph_nodes(block).each do |node|
            i = node["data-i"].to_i
            keep = old_keys[inherited[i]]
            node["data-k"] = keep || "~g#{prefix}.#{i}"
            next if keep
            origin_key = source_keys[derived&.[](i) || between[i]]
            next unless origin_key
            node["data-from"] = origin_key
            source_step = block["data-from-step"]
            node["data-from-step"] = source_step if source_step
          end
          block.remove_attribute("data-suada-flow")
        end
      end

      def replacements(alignment, source_length, target_length)
        # @type var origins: indices
        origins = {}
        old_start = new_start = 0
        alignment.merge(target_length => source_length).each do |new_end, old_end|
          count = [old_end - old_start, new_end - new_start].min
          count.times { |i| origins[new_start + i] = old_start + i }
          old_start = old_end + 1
          new_start = new_end + 1
        end
        origins
      end

      def align(previous, block)
        Diff.pairs(previous, block).to_h { |a, b| [b, a] }
      end

      def glyph_keys(block)
        return {} unless block
        glyph_nodes(block).to_h { |g| [g["data-i"].to_i, g["data-k"].to_s] }
      end

      def glyph_nodes(block)
        glyphs = block.css(".suada-g")
        return glyphs unless block["data-morph"] == "text" && block.at_css("[data-k]:not(.suada-g)")
        glyphs.select { |g| g.ancestors.find { |parent| parent.key?("data-k") }&.[]("data-k") == block["data-k"] }
      end

      def block_group(block, group)
        return if group != :key && block["data-morph"] == "text"
        case group
        when :key then block["data-k"]
        when :text then block.text
        when :slot then block.classes.find { |name| name.start_with?("slot-") }
        end
      end
    end
  end
end
