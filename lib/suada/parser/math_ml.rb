# frozen_string_literal: true

require "cgi/escape"
require "strscan"

module Suada
  class Parser
    class MathML
      SYMBOLS = {
        "alpha" => "α", "beta" => "β", "gamma" => "γ", "delta" => "δ", "epsilon" => "ϵ", "varepsilon" => "ε", "zeta" => "ζ",
        "eta" => "η", "theta" => "θ", "vartheta" => "ϑ", "iota" => "ι", "kappa" => "κ", "lambda" => "λ", "mu" => "μ", "nu" => "ν",
        "xi" => "ξ", "pi" => "π", "rho" => "ρ", "sigma" => "σ", "tau" => "τ", "upsilon" => "υ", "phi" => "ϕ", "varphi" => "φ",
        "chi" => "χ", "psi" => "ψ", "omega" => "ω", "Gamma" => "Γ", "Delta" => "Δ", "Theta" => "Θ", "Lambda" => "Λ", "Xi" => "Ξ",
        "Pi" => "Π", "Sigma" => "Σ", "Upsilon" => "Υ", "Phi" => "Φ", "Psi" => "Ψ", "Omega" => "Ω",
        "ell" => "ℓ", "hbar" => "ℏ", "Re" => "ℜ", "Im" => "ℑ", "aleph" => "ℵ",
        "times" => "×", "div" => "÷", "cdot" => "⋅", "ast" => "∗", "star" => "⋆", "circ" => "∘", "bullet" => "∙", "pm" => "±", "mp" => "∓",
        "oplus" => "⊕", "otimes" => "⊗", "odot" => "⊙", "cup" => "∪", "cap" => "∩", "setminus" => "∖", "wedge" => "∧", "land" => "∧",
        "vee" => "∨", "lor" => "∨", "neg" => "¬", "lnot" => "¬", "top" => "⊤", "bot" => "⊥",
        "le" => "≤", "leq" => "≤", "ge" => "≥", "geq" => "≥", "ne" => "≠", "neq" => "≠", "ll" => "≪", "gg" => "≫", "lt" => "<", "gt" => ">",
        "equiv" => "≡", "approx" => "≈", "sim" => "∼", "simeq" => "≃", "cong" => "≅", "propto" => "∝", "perp" => "⟂", "parallel" => "∥",
        "in" => "∈", "notin" => "∉", "ni" => "∋", "subset" => "⊂", "subseteq" => "⊆", "supset" => "⊃", "supseteq" => "⊇",
        "mid" => "∣", "vdash" => "⊢", "models" => "⊨", "forall" => "∀", "exists" => "∃", "nexists" => "∄", "emptyset" => "∅", "varnothing" => "∅",
        "to" => "→", "rightarrow" => "→", "leftarrow" => "←", "gets" => "←", "leftrightarrow" => "↔", "uparrow" => "↑", "downarrow" => "↓",
        "Rightarrow" => "⇒", "Leftarrow" => "⇐", "Leftrightarrow" => "⇔", "implies" => "⟹", "iff" => "⟺", "mapsto" => "↦",
        "longrightarrow" => "⟶", "longleftarrow" => "⟵",
        "impliedby" => "⟸", "longmapsto" => "⟼", "Longrightarrow" => "⟹", "Longleftarrow" => "⟸", "longleftrightarrow" => "⟷", "Longleftrightarrow" => "⟺",
        "hookrightarrow" => "↪", "hookleftarrow" => "↩", "rightharpoonup" => "⇀", "rightharpoondown" => "⇁", "leftharpoonup" => "↼",
        "leftharpoondown" => "↽", "rightleftharpoons" => "⇌", "leadsto" => "⇝", "twoheadrightarrow" => "↠", "rightarrowtail" => "↣",
        "nearrow" => "↗", "searrow" => "↘", "nwarrow" => "↖", "swarrow" => "↙", "updownarrow" => "↕", "Uparrow" => "⇑", "Downarrow" => "⇓",
        "prec" => "≺", "succ" => "≻", "preceq" => "⪯", "succeq" => "⪰", "asymp" => "≍", "doteq" => "≐", "triangleq" => "≜", "coloneqq" => "≔",
        "subsetneq" => "⊊", "supsetneq" => "⊋", "sqsubseteq" => "⊑", "sqsupseteq" => "⊒", "nmid" => "∤", "nparallel" => "∦", "bowtie" => "⋈",
        "dashv" => "⊣", "vDash" => "⊨", "lesssim" => "≲", "gtrsim" => "≳", "lhd" => "⊲", "rhd" => "⊳", "unlhd" => "⊴", "unrhd" => "⊵",
        "ominus" => "⊖", "oslash" => "⊘", "uplus" => "⊎", "sqcup" => "⊔", "sqcap" => "⊓", "amalg" => "⨿", "wr" => "≀", "diamond" => "⋄",
        "bigcirc" => "◯", "dagger" => "†", "ddagger" => "‡", "square" => "□", "blacksquare" => "■", "checkmark" => "✓", "degree" => "°",
        "varpi" => "ϖ", "varrho" => "ϱ", "varsigma" => "ς", "wp" => "℘", "imath" => "ı", "jmath" => "ȷ", "eth" => "ð", "complement" => "∁",
        "sharp" => "♯", "flat" => "♭", "natural" => "♮", "clubsuit" => "♣", "heartsuit" => "♡", "spadesuit" => "♠", "diamondsuit" => "♢",
        "S" => "§", "P" => "¶", "copyright" => "©", "pounds" => "£", "backslash" => "\\", "dotsb" => "⋯", "dotsc" => "…",
        "lvert" => "|", "rvert" => "|", "lVert" => "‖", "rVert" => "‖", "lbrace" => "{", "rbrace" => "}", "lbrack" => "[", "rbrack" => "]",
        "infty" => "∞", "partial" => "∂", "nabla" => "∇", "angle" => "∠", "triangle" => "△", "prime" => "′", "therefore" => "∴", "because" => "∵",
        "ldots" => "…", "dots" => "…", "cdots" => "⋯", "vdots" => "⋮", "ddots" => "⋱", "colon" => ":",
        "langle" => "⟨", "rangle" => "⟩", "lfloor" => "⌊", "rfloor" => "⌋", "lceil" => "⌈", "rceil" => "⌉", "vert" => "|", "Vert" => "‖",
        "int" => "∫", "iint" => "∬", "iiint" => "∭", "oint" => "∮",
        "{" => "{", "}" => "}", "|" => "‖", "%" => "%", "$" => "$", "&" => "&", "#" => "#", "_" => "_"
      }.freeze
      LIMITS = {
        "sum" => "∑", "prod" => "∏", "coprod" => "∐", "bigcup" => "⋃", "bigcap" => "⋂", "bigoplus" => "⨁", "bigotimes" => "⨂",
        "bigsqcup" => "⨆", "biguplus" => "⨄", "bigodot" => "⨀", "bigvee" => "⋁", "bigwedge" => "⋀", "lim" => "lim", "limsup" => "lim sup", "liminf" => "lim inf", "max" => "max", "min" => "min",
        "sup" => "sup", "inf" => "inf", "det" => "det", "gcd" => "gcd", "Pr" => "Pr", "argmax" => "arg max", "argmin" => "arg min"
      }.freeze
      FUNCTIONS = %w[sin cos tan cot sec csc arcsin arccos arctan sinh cosh tanh log ln lg exp dim ker deg arg hom].freeze
      # Browsers stretch the combining forms to the width of the base, and the spacing forms stay narrow.
      ACCENTS = { "hat" => "ˆ", "bar" => "¯", "vec" => "→", "tilde" => "˜", "dot" => "˙", "ddot" => "¨",
                  "widehat" => "\u0302", "overrightarrow" => "\u20D7", "widetilde" => "~", "overleftarrow" => "\u20D6",
                  "check" => "ˇ", "breve" => "˘", "acute" => "´", "grave" => "`", "mathring" => "˚" }.freeze
      WIDE = %w[widehat overrightarrow overleftarrow widetilde].freeze
      SPACES = { "," => 0.17, ":" => 0.22, ";" => 0.28, " " => 0.25, "!" => -0.17, "quad" => 1, "qquad" => 2 }.freeze
      # MathML Core has no bold or double-struck attribute, so letters map to their Unicode forms.
      ALPHABETS = { "mathbf" => [0x1D400, 0x1D41A, 0x1D7CE], "mathbb" => [0x1D538, 0x1D552, 0x1D7D8], "mathcal" => [0x1D49C, 0x1D4B6, nil],
                    "mathfrak" => [0x1D504, 0x1D51E, nil], "mathsf" => [0x1D5A0, 0x1D5BA, 0x1D7E2], "mathtt" => [0x1D670, 0x1D68A, 0x1D7F6] }.freeze
      # Unicode encoded these letters before it reserved the blocks above.
      EARLIER = { 0x1D53A => "ℂ", 0x1D53F => "ℍ", 0x1D545 => "ℕ", 0x1D547 => "ℙ", 0x1D548 => "ℚ", 0x1D549 => "ℝ", 0x1D551 => "ℤ",
                  0x1D49D => "ℬ", 0x1D4A0 => "ℰ", 0x1D4A1 => "ℱ", 0x1D4A3 => "ℋ", 0x1D4A4 => "ℐ", 0x1D4A7 => "ℒ", 0x1D4A8 => "ℳ",
                  0x1D4AD => "ℛ", 0x1D4BA => "ℯ", 0x1D4BC => "ℊ", 0x1D4C4 => "ℴ",
                  0x1D506 => "ℭ", 0x1D50B => "ℌ", 0x1D50C => "ℑ", 0x1D515 => "ℜ", 0x1D51D => "ℨ" }.freeze
      # Commands that look the same on a slide, or nearly so.
      ALIASES = { "mathscr" => "mathcal", "mathbbm" => "mathbb", "pmb" => "boldsymbol", "mbox" => "text", "textrm" => "text", "textnormal" => "text",
                  "cfrac" => "dfrac", "dbinom" => "binom", "tbinom" => "binom", "stackrel" => "overset" }.freeze
      TEXT = { "textbf" => "font-weight:bold", "textit" => "font-style:italic", "texttt" => "font-family:monospace", "textsf" => "font-family:sans-serif" }.freeze
      ARROWS = { "xrightarrow" => "→", "xleftarrow" => "←" }.freeze
      # Bold letters that keep their slant, with the Greek ones that \mathbf leaves alone.
      BOLD = { 0x41..0x5A => 0x1D468, 0x61..0x7A => 0x1D482, 0x30..0x39 => 0x1D7CE, 0x391..0x3A9 => 0x1D71C, 0x3B1..0x3C9 => 0x1D736 }.flat_map do |range, start|
        range.map { |code| [[code].pack("U"), [start + code - range.begin].pack("U")] }
      end.to_h.merge("∇" => "𝜵", "∂" => "𝝏", "ϵ" => "𝝐", "ϑ" => "𝝑", "ϕ" => "𝝓").freeze
      # Each environment has an opening fence, a closing fence and a column alignment that repeats.
      ENVIRONMENTS = {
        "aligned" => ["", "", "rl"], "align" => ["", "", "rl"], "align*" => ["", "", "rl"], "split" => ["", "", "rl"],
        "gathered" => ["", "", "c"], "gather" => ["", "", "c"], "gather*" => ["", "", "c"], "equation" => ["", "", "c"], "equation*" => ["", "", "c"],
        "cases" => ["{", "", "l"], "dcases" => ["{", "", "l"], "rcases" => ["", "}", "l"],
        "matrix" => ["", "", "c"], "smallmatrix" => ["", "", "c"], "pmatrix" => ["(", ")", "c"], "bmatrix" => ["[", "]", "c"], "Bmatrix" => ["{", "}", "c"],
        "vmatrix" => ["|", "|", "c"], "Vmatrix" => ["‖", "‖", "c"], "array" => ["", "", "c"]
      }.freeze
      ALIGN = { "l" => "left", "r" => "right", "c" => "center" }.freeze
      SIZES = { "big" => 1.2, "Big" => 1.8, "bigg" => 2.4, "Bigg" => 3 }.freeze
      # The text sizes of LaTeX.
      SCALES = { "tiny" => 0.5, "scriptsize" => 0.7, "footnotesize" => 0.8, "small" => 0.9, "normalsize" => 1.0, "large" => 1.2,
                 "Large" => 1.44, "LARGE" => 1.73, "huge" => 2.07, "Huge" => 2.49 }.freeze
      OTHERS = %w[frac dfrac tfrac binom sqrt text mathrm boldsymbol bm color textcolor TeX LaTeX KaTeX operatorname overline underline underbrace overbrace underset overset pmod bmod mod left right middle begin end
                  rm bf it mathit not limits nolimits displaystyle textstyle boxed phantom hspace substack
                  cancel over choose tag label notag nonumber].freeze
      # A symbol that a command draws can also be typed.
      TYPED = %r{[\p{L}\p{Sm}+*\-/=<>|!.,:;?·#{SYMBOLS.values.grep(/[^\p{ASCII}\p{L}\p{Sm}]/).uniq.join}]}
      COMMANDS = [SYMBOLS, LIMITS, ACCENTS, SPACES, ALPHABETS, ALIASES, TEXT, ARROWS, SCALES].flat_map(&:keys).concat(FUNCTIONS, OTHERS).grep(/\A[a-zA-Z]+\z/).freeze
      # The names that both LaTeX and CSS know.
      PLAIN = /\s*\{[^{}\\]+\}/
      # The text of a letter or a number.
      TOKEN = /(?<=<mi>|<mn>)[^<&]+/
      TALL = /<m(?:frac|under|over>|table|sqrt|root)|(?:stretchy|movablelimits)="true"|[∫∬∭∮]/
      FENCED = %r{<mo>([⌊⌈⟨\{])</mo>((?:(?!<mo>[⌊⌈⟨\{⌋⌉⟩\}]</mo>).)*)<mo>([⌋⌉⟩\}])</mo>}m
      ROW_END = /[}\])&]|\\\\|\\(?:end|right)(?![a-zA-Z])/
      NAMED = /\A<mo(?: movablelimits="true")? lspace/
      THIN = '<mspace width="0.17em"></mspace>'
      SIGN = %r{\A<mo>[+−±∓]</mo>\z}
      # An escaped < or > also ends in a semicolon.
      BEFORE_SIGN = %r{[=≤≥≠≈≡∼∝∈→⇒⟹⇔⟺,;:+−±×⋅∗/]</mo>\z}
      ORDINARY = "∞∅∇∂∠△⊤⊥%$&#_℘∁□■✓°♯♭♮♣♡♠♢§¶©£\\"
      private_constant :COMMANDS, :PLAIN, :TOKEN, :TALL, :FENCED, :ROW_END, :NAMED, :THIN, :SIGN, :BEFORE_SIGN, :ORDINARY

      def initialize(source, file, line)
        @scanner = StringScanner.new(source)
        @file = file
        @line = line
        @scale = 1.0
      end

      def render(display)
        body = row(0)
        if display == "block" && @scanner.check(/\\\\/)
          lines = [[body]]
          lines << [row(0, blank: true)] while @scanner.skip(/\\\\(?:\[[^\]]*\])?/)
          lines.pop if lines.fetch(-1) == [""]
          body = table(lines, "c", equations: true)
        end
        unless @scanner.eos?
          if @scanner.check(/&|\\\\/)
            fail_at("'#{@scanner.scan(/&|\\\\/)}' needs an environment in math", 'put the lines between \begin{aligned} and \end{aligned}')
          end
          fail_at("unexpected '#{@scanner.scan(/\\[a-zA-Z]+|./m)}' in math")
        end
        body = body.gsub(FENCED) { $2.to_s.match?(TALL) ? $&.to_s : %(<mo stretchy="false">#{$1}</mo>#{$2}<mo stretchy="false">#{$3}</mo>) }
        %(<math display="#{display}"><mrow>#{body}</mrow></math>)
      end

      private

      def row(depth, blank: false)
        result = +""
        spaced = false
        loop do
          @scanner.skip(/\s+/)
          break if @scanner.eos? || @scanner.check(ROW_END)
          if !result.empty? && @scanner.skip(/\\(over|choose)(?![a-zA-Z])/)
            choose = @scanner[1] == "choose"
            fraction = %(<mfrac#{' linethickness="0"' if choose}><mrow>#{result}</mrow><mrow>#{row(depth + 1)}</mrow></mfrac>)
            return choose ? "<mrow><mo>(</mo>#{fraction}<mo>)</mo></mrow>" : fraction
          end
          # As in TeX, a script needs no base.
          base = @scanner.check(/[_^]/) ? "<mrow></mrow>" : atom(depth)
          # As in TeX, a function name keeps a thin space from a preceding term and a sign after an operator stays with its operand.
          named = base.match?(NAMED)
          result << THIN if named && !spaced && !result.empty? && !result.end_with?("</mo>")
          base = base.sub("<mo>", '<mo form="prefix">') if base.match?(SIGN) && result.match?(BEFORE_SIGN)
          scripted = scripts(base, depth)
          # WebKit drops the space of a function name that carries scripts.
          spaced = named && scripted != base && !@scanner.check(/\s*(?:[(\[)\]}&]|\\\\|\z)/)
          result << (named && scripted != base ? scripted.sub('rspace="0.17em"', 'rspace="0"') : scripted)
          result << THIN if spaced
        end
        fail_at("empty math expression") if result.empty? && !blank
        result
      end

      def scripts(base, depth)
        found = {} #: Hash[String, String]
        below = base.start_with?('<mo movablelimits="true"', "<munder>", "<mover>")
        if @scanner.skip(/\s*\\(no)?limits(?![a-zA-Z])/)
          below = !@scanner[1]
          base = base.sub(/\A<mo(?: movablelimits="true")?(?=[ >])/, '<mo movablelimits="false"')
        end
        while (script = @scanner.scan(/\s*(?:[_^]|'+)/)&.strip)
          kind = script.start_with?("'") ? "^" : script
          fail_at("repeated '#{kind}' in math") if found.key?(kind)
          found[kind] = script == kind ? atom(depth + 1, single: true) : "<mo>#{'′' * script.size}</mo>"
        end
        return base if found.empty?

        sub, sup = found.values_at("_", "^")
        # These bases carry their scripts below and above. The browser moves them to the side in inline math.
        names = below ? %w[munder mover munderover] : %w[msub msup msubsup]
        name = names.fetch(sub && sup ? 2 : (sup ? 1 : 0))
        "<#{name}>#{base}#{sub}#{sup}</#{name}>"
      end

      def atom(depth, single: false)
        fail_at("math expression is nested too deeply", "use at most 64 levels of math groups") if depth > 64
        @scanner.skip(/\s+/)
        if (opening = @scanner.scan(/[{(\[]/))
          content = row(depth + 1, blank: opening == "{" && !single)
          # Half-open intervals such as [0, 1) mix both kinds.
          closing = @scanner.scan(opening == "{" ? /\}/ : /[)\]]/)
          fail_at("missing '#{{ '{' => '}', '(' => ')', '[' => ']' }.fetch(opening)}' in math") unless closing
          # WebKit enlarges and raises a stretchy bracket even around a single letter.
          open = content.match?(TALL) ? "<mo>" : '<mo stretchy="false">'
          content = "#{open}#{opening}</mo>#{content}#{open}#{closing}</mo>" unless opening == "{"
          return "<mrow>#{content}</mrow>"
        end
        return command(@scanner[1].to_s, depth) if @scanner.scan(/\\([a-zA-Z]+|[^a-zA-Z\s]| )/)
        if (number = @scanner.scan(single ? /\d/ : /\d+(?:\.\d+)?/))
          return "<mn>#{number}</mn>"
        end

        value = @scanner.scan(TYPED)
        fail_at("expected a math symbol or group") unless value
        symbol(value)
      end

      def symbol(value)
        value = "−" if value == "-"
        return %(<mo stretchy="false" lspace="0" rspace="0">#{value}</mo>) if %w[| ‖].include?(value)

        tag = value.match?(/\p{L}/) || ORDINARY.include?(value) ? "mi" : "mo"
        "<#{tag}>#{CGI.escapeHTML(value)}</#{tag}>"
      end

      def command(name, depth)
        name = ALIASES.fetch(name, name)
        if (value = SYMBOLS[name]) then return symbol(value)
        elsif (value = LIMITS[name]) then return operator(value, limits: true)
        elsif FUNCTIONS.include?(name) then return operator(name)
        elsif (value = SPACES[name]) then return %(<mspace width="#{value}em"></mspace>)
        elsif (value = ACCENTS[name])
          return %(<mover accent="true">#{argument(depth)}<mo stretchy="#{WIDE.include?(name)}">#{value}</mo></mover>)
        elsif (value = ALPHABETS[name])
          return "<mi>#{letters(raw_argument(name), value)}</mi>" if @scanner.check(PLAIN)

          return argument(depth).gsub(TOKEN) { letters($&.to_s, value) }
        elsif (value = TEXT[name]) then return %(<mtext style="#{value}">#{CGI.escapeHTML(raw_argument(name)).tr(' ', "\u00A0")}</mtext>)
        elsif (value = ARROWS[name]) then return arrow(value, depth)
        elsif (value = SCALES[name]) then return scaled(value) { row(depth + 1, blank: true) }
        end

        case name
        when "frac" then "<mfrac>#{argument(depth)}#{argument(depth)}</mfrac>"
        when "dfrac", "tfrac" then %(<mstyle displaystyle="#{name == 'dfrac'}"><mfrac>#{argument(depth)}#{argument(depth)}</mfrac></mstyle>)
        when "binom" then %(<mrow><mo>(</mo><mfrac linethickness="0">#{argument(depth)}#{argument(depth)}</mfrac><mo>)</mo></mrow>)
        when "sqrt" then root(depth)
        when "text" then "<mtext>#{CGI.escapeHTML(raw_argument(name)).tr(' ', "\u00A0")}</mtext>"
        when "mathrm"
          return argument(depth).gsub("<mi>", '<mi mathvariant="normal">') unless @scanner.check(PLAIN)

          %(<mi mathvariant="normal">#{CGI.escapeHTML(raw_argument(name))}</mi>)
        when "boldsymbol", "bm" then argument(depth).gsub(TOKEN) { BOLD.fetch($&.to_s) { |text| text.gsub(/\d/, BOLD) } }
        when "rm" then "<mrow>#{row(depth + 1, blank: true).gsub('<mi>', '<mi mathvariant="normal">')}</mrow>"
        when "bf" then "<mrow>#{row(depth + 1, blank: true).gsub(TOKEN) { letters($&.to_s, ALPHABETS.fetch('mathbf')) }}</mrow>"
        when "it" then "<mrow>#{row(depth + 1, blank: true)}</mrow>"
        when "mathit" then argument(depth)
        when "not"
          # A symbol such as ∉ has a character of its own, and the others get a stroke.
          argument(depth).sub(/(?<=>)[^<>]+(?=<)/) { |text| CGI.escapeHTML("#{CGI.unescapeHTML(text)}\u0338".unicode_normalize(:nfc)) }
        when "displaystyle", "textstyle" then %(<mstyle displaystyle="#{name == 'displaystyle'}">#{row(depth + 1, blank: true)}</mstyle>)
        when "boxed" then %(<mrow style="border:.06em solid;padding:.25em .35em">#{argument(depth)}</mrow>)
        when "cancel"
          %(<mrow style="padding:.1em .15em;background:linear-gradient(to top left,transparent calc(50% - .04em),currentColor 0 calc(50% + .04em),transparent 0)">#{argument(depth)}</mrow>)
        when "tag" then %(<mrow><mspace width="2em"></mspace><mtext>(#{CGI.escapeHTML(raw_argument(name))})</mtext></mrow>)
        when "label", "notag", "nonumber"
          raw_argument(name) if name == "label"
          "<mrow></mrow>"
        when "phantom" then "<mphantom>#{argument(depth)}</mphantom>"
        when "hspace"
          width = raw_argument(name).strip
          fail_at("unsupported math space '#{width}'", "write a width such as 1em or 12px") unless width.match?(/\A-?(?:\d+(?:\.\d+)?|\.\d+)(?:em|ex|px|pt)\z/)
          %(<mspace width="#{width}"></mspace>)
        when "substack"
          fail_at("\\substack needs lines in braces", "write \\substack{a \\\\ b}") unless @scanner.skip(/\s*\{/)
          lines = [row(depth + 1)]
          lines << row(depth + 1) while @scanner.skip(/\\\\/)
          fail_at("missing '}' in math") unless @scanner.skip(/\}/)
          %(<mtable style="math-depth:inherit"><mtr><mtd style="padding:0">#{lines.join('</mtd></mtr><mtr><mtd style="padding:0">')}</mtd></mtr></mtable>)
        when "color" then colored { row(depth + 1, blank: true) }
        when "textcolor" then colored { argument(depth) }
        when "TeX", "LaTeX", "KaTeX" then "<mtext>#{name}</mtext>"
        when "operatorname"
          limits = !@scanner.skip(/\*/).nil?
          operator(raw_argument(name).gsub("\\,", "\u2009"), limits:)
        when "mod" then %(<mrow><mspace width="1em"></mspace>#{operator(name)}</mrow>)
        when "bmod" then "<mo>mod</mo>"
        when "pmod" then %(<mrow><mspace width="1em"></mspace><mo stretchy="false">(</mo>#{operator('mod')}#{argument(depth)}<mo stretchy="false">)</mo></mrow>)
        when "overline", "underline"
          side = name == "overline" ? "top" : "bottom"
          %(<mrow style="border-#{side}:.06em solid;padding-#{side}:.1em">#{argument(depth)}</mrow>)
        when "underbrace" then "<munder>#{argument(depth)}<mo stretchy=\"true\">⏟</mo></munder>"
        when "overbrace" then "<mover>#{argument(depth)}<mo stretchy=\"true\">⏞</mo></mover>"
        when "underset", "overset"
          script = argument(depth)
          tag = name == "underset" ? "munder" : "mover"
          "<#{tag}>#{argument(depth)}#{script}</#{tag}>"
        when "left" then fenced(depth)
        when "middle" then %(<mo stretchy="true">#{delimiter(name)}</mo>)
        when /\A(big|Big|bigg|Bigg)[lrm]?\z/
          size = SIZES.fetch($1.to_s)
          %(<mo stretchy="true" lspace="0" rspace="0" minsize="#{size}em" maxsize="#{size}em">#{delimiter(name)}</mo>)
        when "begin" then environment(depth)
        else
          fail_at("unsupported math command '\\#{name}'", Hint.near(name, COMMANDS, "use a supported math command or a Unicode symbol"))
        end
      end

      def arrow(value, depth)
        below = row(depth + 1) if @scanner.skip(/\s*\[/)
        fail_at("missing ']' in math") if below && !@scanner.skip(/\]/)
        below, above = [below, argument(depth)].map { |text| %(<mrow style="padding:0 .5em">#{text}</mrow>) if text }
        line = %(<mo stretchy="true">#{value}</mo>)
        below ? "<munderover>#{line}#{below}#{above}</munderover>" : "<mover>#{line}#{above}</mover>"
      end

      def argument(depth) = atom(depth + 1, single: true)

      # In LaTeX, a size does not depend on the size around it.
      def scaled(size)
        around, @scale = @scale, size
        %(<mrow style="font-size:#{(size / around).round(3)}em">#{yield}</mrow>)
      ensure
        @scale = around || 1.0
      end

      def colored
        color = raw_argument("color").strip
        unless Colors.hex(color)
          fail_at("unsupported math color '#{color}'", Hint.near(color, Colors::NAMES.keys, "use a hex color such as #c00 or a CSS color name such as navy"))
        end
        %(<mrow style="color:#{color}">#{yield}</mrow>)
      end

      def raw_argument(name)
        value = @scanner[1].to_s.gsub(/\\([%$&#_ ])/, '\1') if @scanner.scan(/\s*\{([^{}]+)\}/)
        value || fail_at("\\#{name} needs text in braces", "write \\#{name}{…} without nested braces")
      end

      def operator(name, limits: false)
        spacing = name.match?(/\p{L}/) ? %( lspace="0" rspace="#{@scanner.check(/\s*[(\[]/) ? 0 : 0.17}em") : ""
        %(<mo#{' movablelimits="true"' if limits}#{spacing}>#{CGI.escapeHTML(name)}</mo>)
      end

      def letters(text, starts)
        upper, lower, digit = starts
        text.gsub(/[A-Za-z0-9]/) do |char|
          first, start = case char
                         when "A".."Z" then ["A", upper]
                         when "a".."z" then ["a", lower]
                         else ["0", digit]
                         end
          next char unless start

          code = start + char.ord - first.ord
          EARLIER.fetch(code) { [code].pack("U") }
        end.then { |value| CGI.escapeHTML(value) }
      end

      def root(depth)
        return "<msqrt>#{argument(depth)}</msqrt>" unless @scanner.skip(/\s*\[/)

        index = row(depth + 1)
        fail_at("missing ']' in math") unless @scanner.skip(/\]/)
        "<mroot>#{argument(depth)}<mrow>#{index}</mrow></mroot>"
      end

      def delimiter(name)
        @scanner.skip(/\s+/)
        return "" if @scanner.skip(/\./)

        value = @scanner.scan(%r{[()\[\]|/<>]}) || (SYMBOLS[@scanner[1].to_s] if @scanner.scan(/\\([a-zA-Z]+|[{}|])/))
        fail_at("\\#{name} needs a delimiter", "write a bracket, a bar or . after \\#{name}") unless value
        CGI.escapeHTML(value.tr("<>", "⟨⟩"))
      end

      def fenced(depth)
        opening = delimiter("left")
        content = row(depth + 1, blank: true)
        fail_at("missing '\\right' in math") unless @scanner.skip(/\\right(?![a-zA-Z])/)
        fence(opening, content, delimiter("right"))
      end

      def fence(opening, content, closing)
        opening, closing = [opening, closing].map { |mark| %(<mo stretchy="#{content.match?(TALL)}">#{mark}</mo>) unless mark.empty? }
        "<mrow>#{opening}#{content}#{closing}</mrow>"
      end

      def environment(depth)
        name = @scanner.scan(/\s*\{([^{}]*)\}/) ? @scanner[1].to_s : ""
        opening, closing, columns = ENVIRONMENTS.fetch(name) do
          fail_at("unsupported math environment '#{name}'", Hint.near(name, ENVIRONMENTS.keys, "use one of: #{ENVIRONMENTS.keys.join(', ')}"))
        end
        if name == "array"
          columns = @scanner[1].to_s.delete(" ") if @scanner.scan(/\s*\{([lcr| ]*[lcr][lcr| ]*)\}/)
          fail_at("array needs its column alignment", "write \\begin{array}{lcr} with one of l, c and r for each column") unless @scanner.matched?
        end
        rows = [[]] #: Array[Array[String]]
        lines = [] #: Array[Integer]
        loop do
          lines << (rows.size - 1) if rows.fetch(-1).empty? && @scanner.skip(/(?:\s*\\hline(?![a-zA-Z]))+/)
          rows.fetch(-1) << row(depth + 1, blank: true)
          if @scanner.skip(/&/) then next
          elsif @scanner.skip(/\\\\(?:\[[^\]]*\])?/) then rows << []
          else break
          end
        end
        fail_at("missing '\\end{#{name}}' in math") unless @scanner.skip(/\\end\s*\{#{Regexp.escape(name)}\}/)
        rows.pop if rows.fetch(-1) == [""]
        fail_at("empty math expression") if rows.empty?
        fence(opening, table(rows, columns, equations: columns == "rl" || name.start_with?("gather", "equation", "dcases"), lines:), closing)
      end

      # The lines above rows come from \hline, and the lines beside columns from | in the column alignment.
      def table(rows, columns, equations: false, lines: [])
        gaps = columns.split(/[lcr]/, -1)
        columns = columns.delete("|")
        body = rows.each_with_index.map do |cells, number|
          cells.each_with_index.map do |cell, index|
            # A relation after & keeps the space it would have between two terms.
            cell = cell.sub(/\A<mo>/, '<mo form="infix">') if equations && index.odd?
            align = ALIGN.fetch(columns[index % columns.size].to_s)
            padding = columns == "rl" ? ";padding-inline:#{index.positive? && index.even? ? '2em' : '0'} 0" : ""
            sides = { "top" => lines.include?(number), "bottom" => number == rows.size - 1 && lines.include?(rows.size),
                      "left" => gaps[index].to_s.include?("|"), "right" => index == columns.size - 1 && gaps.fetch(-1).include?("|") }.select { |_, line| line }.keys
            padding += sides.map { |side| ";border-#{side}:.06em solid" }.join
            %(<mtd style="text-align:#{align}#{padding}"><mrow>#{cell}</mrow></mtd>)
          end.join
        end
        %(<mtable#{' displaystyle="true"' if equations}><mtr>#{body.join('</mtr><mtr>')}</mtr></mtable>)
      end

      def fail_at(message, help = "check the math delimiters, braces and script arguments")
        line = @line + @scanner.string.byteslice(0, @scanner.pos).to_s.count("\n")
        raise BuildError.new(kind: :parse, file: @file, line:, message:, help:)
      end
    end
  end
end
