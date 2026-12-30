# frozen_string_literal: true

require "suada"
require "tmpdir"

RSpec.describe "tables from CSV" do
  around { |example| Dir.mktmpdir { |dir| @dir = dir and example.run } }

  def compile(body, name = "deck.md")
    path = File.join(@dir, name)
    File.write(path, "# Sales\n\n#{body}\n")
    Suada.compile(path)
  end

  def table(body) = Nokogiri::HTML5.fragment(compile(body).slides.first.steps.last.html).at_css("table")

  def cells(body) = table(body).css("tr").map { |row| row.css("th, td").map(&:text) }

  it "reads quoted cells, line breaks and pasted tabs as plain text" do
    expect(cells(%(```csv\nName,Note\n"A, B","say ""hi"""\n<b>,*5" pipe*\n,,\n```\n).sub(",,\n", ",\n"))).to eq([%w[Name Note], ["A, B", 'say "hi"'], ["<b>", '*5" pipe*']])
    pasted = table("```tsv\nItem\tPrice\n\"Latte\nlarge\"\t¥1,450\nTea\t\n```")
    expect([pasted.css("br").size, pasted.css("td").map(&:text)]).to eq([1, ["Lattelarge", "¥1,450", "Tea", ""]])
  end

  it "reads semicolons and tabs when the header has no commas" do
    { ";" => ["1,5", "x"], "\t" => ["1,5", "x;y"] }.each do |mark, row|
      expect(cells("```csv\n\"Cups, net\"#{mark}Note\n#{row.join(mark)}\n```")).to eq([["Cups, net", "Note"], row])
    end
    expect(cells("```csv\n\n\"Net\nsales\";Note\n1;x,y\n```")).to eq([%w[Netsales Note], ["1", "x,y"]])
    expect(cells("```csv\nA;B,C\n1;2,3\n```")).to eq([["A;B", "C"], ["1;2", "3"]])
    expect(cells("```csv\nName\na;b\n```")).to eq([["Name"], ["a;b"]])
  end

  it "aligns only columns of numbers and works like a Markdown table in components" do
    expect(table("```csv\nDay,Cups,Note\nMon,\"1,200\",3 left\nTue,-4.5%,2\n```").css("th").map { |cell| cell["align"] }).to eq([nil, "right", nil])
    expect(table("```csv\nDay,Cups,Gain\nMon,１２０,▲5\nTue,80,3\n```").css("th").map { |cell| cell["align"] }).to eq([nil, "right", "right"])
    mixed = "```csv\nMonth,Price,Left,Empty,Size,Time\n1月,\"1,200円\",5,,3px,5分\n2月,900円,,,4em,30秒\n```"
    expect(table(mixed).css("th").map { |cell| cell["align"] }).to eq([nil, "right", "right", nil, nil, nil])
    drawn = ["```csv\nDrink,Cups\nLatte,32\nTea,12\n```", "| Drink | Cups |\n| --- | --: |\n| Latte | 32 |\n| Tea | 12 |"].map do |source|
      table("::: {use=bars}\n#{source}\n:::").css("td").map { |cell| [cell.text, cell["align"], cell["style"]] }
    end
    expect(drawn.first).to eq(drawn.last)
  end

  it "reads a file again after it changes and points to the line at fault" do
    file = File.join(@dir, "sales.csv")
    File.binwrite(file, "\uFEFFDay,Cups\r\nMon,3\r\nTue,4\r\n")
    expect(cells("```csv {src=sales.csv range=1-2}\n```")).to eq([%w[Day Cups], %w[Mon 3]])
    expect(cells("```csv {src=sales.csv}\n```")).to eq([%w[Day Cups], %w[Mon 3], %w[Tue 4]])
    session = Suada::Pipeline::Session.new(File.join(@dir, "deck.md"))
    expect(session.compile.slides.first.html).to include("Tue")
    File.write(file, "Day,Cups\nWed,5\n")
    expect(session.compile.slides.first.html).to include("Wed")
    File.write(file, "Day,Cups\nMon,3\nTue\n")
    expect { compile("```csv {src=sales.csv}\n```") }.to raise_error(Suada::BuildError) { |error| expect([File.basename(error.file), error.line]).to eq(["sales.csv", 3]) }
  end

  it "explains text that is not a table" do
    { "a,b\n1,2,3" => [5, /3 cells/], "a,b" => [4, /at least one row/], "a,b\n1,2\n\"x,1" => [6, /unmatched/], "a,b\n\"x\"y,1" => [5, /follows a quoted cell/] }.each do |text, (line, message)|
      expect { compile("```csv\n#{text}\n```") }.to raise_error(Suada::BuildError, message) { |error| expect(error.line).to eq(line) }
    end
    ["csv {title=x}\na,b\n1,2", "csv {src=sales.csv lines}"].each { |fence| expect { compile("```#{fence}\n```") }.to raise_error(Suada::BuildError, /unsupported attribute/) }
    expect { compile("```CSV\na,b\n```") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to start_with("did you mean 'csv'?") }
    File.write(File.join(@dir, "sales.csv"), "")
    expect { compile("```csv {src=sales.csv}\n```") }.to raise_error(Suada::BuildError, /at least one row/) { |error| expect([File.basename(error.file), error.line]).to eq(["sales.csv", 1]) }
    File.binwrite(File.join(@dir, "sales.csv"), "月,数\n1月,3\n".encode("Windows-31J"))
    expect { compile("```csv {src=sales.csv}\n```") }.to raise_error(Suada::BuildError) { |error| expect(error.help).to include("CSV UTF-8") }
  end

  it "picks columns by name in the given order" do
    data = %(Month,Shop,"Sales, net",Note\nMay,A,12,x\n)
    File.write(File.join(@dir, "wide.csv"), data)
    ["\n#{data}```", " src=wide.csv}\n```"].zip([%(columns='"Sales, net",Month'}), %(columns='"Sales, net",Month')]).each do |rest, columns|
      expect(cells("```csv {#{columns}#{rest}")).to eq([["Sales, net", "Month"], %w[12 May]])
    end
    ["columns=Mont}\n#{data}```", "columns=Mont src=wide.csv}\n```"].each do |rest|
      expect { compile("```csv {#{rest}") }.to raise_error(Suada::BuildError, "unknown column 'Mont'") { |error| expect([File.basename(error.file), error.line, error.help]).to match(["deck.md", 3, /did you mean 'Month'/]) }
    end
  end
end
