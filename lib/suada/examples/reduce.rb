# frozen_string_literal: true

stack = [1, "+", 2]
# suada:start sum
left, operator, right = stack.pop(3)
raise unless operator == "+" && left.is_a?(Integer) && right.is_a?(Integer)
stack << (left + right)
# suada:end sum
raise unless stack == [3]
