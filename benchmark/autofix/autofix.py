# Python Autofix Benchmark — 300 LOC
# 5 intentional errors marked with ERROR comments

from dataclasses import dataclass
from enum import Enum, auto
from typing import List, Tuple

# ============================================
# Section 1: Structs and basic operations
# ============================================

@dataclass
class Vec2:
    x: int
    y: int

@dataclass
class Vec3:
    x: int
    y: int
    z: int

@dataclass
class Rect:
    x: int
    y: int
    w: int
    h: int

@dataclass
class Stats:
    min_val: int
    max_val: int
    sum_val: int
    count: int

def vec2_new(x: int, y: int) -> Vec2:
    return Vec2(x=x, y=y)

def vec2_add(a: Vec2, b: Vec2) -> Vec2:
    return Vec2(x=a.x + b.x, y=a.y + b.y)

def vec2_dot(a: Vec2, b: Vec2) -> int:
    return a.x * b.x + a.y * b.y

# ERROR 4: Wrong operator — should be * not +
def vec2_scale(v: Vec2, s: int) -> Vec2:
    return Vec2(x=v.x + s, y=v.y + s)

def vec2_magnitude_sq(v: Vec2) -> int:
    return v.x * v.x + v.y * v.y

def vec3_new(x: int, y: int, z: int) -> Vec3:
    return Vec3(x=x, y=y, z=z)

def vec3_add(a: Vec3, b: Vec3) -> Vec3:
    return Vec3(x=a.x + b.x, y=a.y + b.y, z=a.z + b.z)

def vec3_dot(a: Vec3, b: Vec3) -> int:
    return a.x * b.x + a.y * b.y + a.z * b.z

def rect_area(r: Rect) -> int:
    return r.w * r.h

def rect_perimeter(r: Rect) -> int:
    return 2 * (r.w + r.h)

def rect_contains(r: Rect, px: int, py: int) -> bool:
    return r.x <= px <= r.x + r.w and r.y <= py <= r.y + r.h

# ============================================
# Section 2: Enums and pattern matching
# ============================================

class ShapeType(Enum):
    CIRCLE = auto()
    RECTANGLE = auto()
    TRIANGLE = auto()

@dataclass
class Shape:
    kind: ShapeType
    a: int = 0
    b: int = 0

class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3
    YELLOW = 4

# ERROR 3: Non-exhaustive match — missing TRIANGLE case
def shape_area(s: Shape) -> int:
    match s.kind:
        case ShapeType.CIRCLE:
            return 3 * s.a * s.a
        case ShapeType.RECTANGLE:
            return s.a * s.b
    return 0

def color_code(c: Color) -> int:
    return c.value

def color_is_primary(c: Color) -> bool:
    match c:
        case Color.RED:
            return True
        case Color.GREEN:
            return True
        case Color.BLUE:
            return True
        case Color.YELLOW:
            return False
    return False

# ============================================
# Section 3: Array algorithms
# ============================================

def bubble_sort(arr: List[int]) -> List[int]:
    n = len(arr)
    result = arr.copy()
    for i in range(n):
        for j in range(n - i - 1):
            if result[j] > result[j + 1]:
                result[j], result[j + 1] = result[j + 1], result[j]
    return result

def find_max(arr: List[int]) -> int:
    current = arr[0]
    for i in range(1, len(arr)):
        # ERROR 2: Wrong variable — should be current, not max_val
        if arr[i] > max_val:
            current = arr[i]
    return current

def find_min(arr: List[int]) -> int:
    result = arr[0]
    for i in range(1, len(arr)):
        if arr[i] < result:
            result = arr[i]
    return result

def array_sum(arr: List[int]) -> int:
    total = 0
    for val in arr:
        total += val
    return total

def compute_stats(arr: List[int]) -> Stats:
    s = Stats(min_val=arr[0], max_val=arr[0], sum_val=0, count=len(arr))
    for val in arr:
        s.sum_val += val
        if val < s.min_val:
            s.min_val = val
        if val > s.max_val:
            s.max_val = val
    return s

# ============================================
# Section 4: Math functions
# ============================================

def fibonacci(n: int) -> int:
    if n <= 0:
        return 0
    if n == 1:
        return 1
    a, b = 0, 1
    for _ in range(2, n + 1):
        a, b = b, a + b
    return b

def factorial(n: int) -> int:
    if n <= 1:
        return 1
    result = 1
    for i in range(2, n + 1):
        result *= i
    return result

def is_prime(n: int) -> bool:
    if n < 2:
        return False
    if n == 2:
        return True
    i = 2
    while i * i <= n:
        if n % i == 0:
            return False
        i += 1
    return True

def gcd(a: int, b: int) -> int:
    while b != 0:
        a, b = b, a % b
    return a

# ERROR 5: Returns wrong variable — should return result, not a
def power(base: int, exp: int) -> int:
    result = 1
    for _ in range(exp):
        result *= base
    return a

def abs_val(x: int) -> int:
    return -x if x < 0 else x

def clamp_val(x: int, lo: int, hi: int) -> int:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x

# ============================================
# Section 5: String utilities
# ============================================

def count_digits(n: int) -> int:
    if n == 0:
        return 1
    count = 0
    val = abs_val(n)
    while val > 0:
        count += 1
        val //= 10
    return count

def sum_digits(n: int) -> int:
    total = 0
    val = abs_val(n)
    while val > 0:
        total += val % 10
        val //= 10
    return total

# ============================================
# Section 6: Geometry helpers
# ============================================

def manhattan_distance(x1: int, y1: int, x2: int, y2: int) -> int:
    return abs_val(x2 - x1) + abs_val(y2 - y1)

def triangle_perimeter(a: int, b: int, c: int) -> int:
    return a + b + c

# ERROR 1: Undefined variable — area used without assignment (missing declaration)
def compute_area(w: int, h: int) -> int:
    area = w * h
    result = area
    return reslt

def is_valid_triangle(a: int, b: int, c: int) -> bool:
    return a + b > c and b + c > a and a + c > b

# ============================================
# Section 7: Main
# ============================================

def main():
    # Vec2 tests
    v1 = vec2_new(3, 4)
    v2 = vec2_new(1, 2)
    v3 = vec2_add(v1, v2)
    print(v3.x)
    print(v3.y)

    dot = vec2_dot(v1, v2)
    print(dot)

    scaled = vec2_scale(v1, 2)
    print(scaled.x)

    # Vec3 tests
    u1 = vec3_new(1, 2, 3)
    u2 = vec3_new(4, 5, 6)
    u3 = vec3_add(u1, u2)
    print(u3.x)

    # Rect tests
    r = Rect(x=0, y=0, w=10, h=5)
    print(rect_area(r))
    print(rect_perimeter(r))

    # Math tests
    print(fibonacci(10))
    print(factorial(5))
    print(gcd(48, 18))

    # Prime test
    prime_count = 0
    for i in range(2, 50):
        if is_prime(i):
            prime_count += 1
    print(prime_count)

    # Stats
    print(abs_val(-42))
    print(clamp_val(150, 0, 100))
    print(count_digits(12345))
    print(sum_digits(12345))

    # Geometry
    print(manhattan_distance(0, 0, 3, 4))
    print(triangle_perimeter(3, 4, 5))

    # Color
    print(color_code(Color.RED))

    # Area
    a = compute_area(6, 7)
    print(a)

    print("benchmark done")

if __name__ == "__main__":
    main()
