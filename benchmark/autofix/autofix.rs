// Rust Autofix Benchmark — 300 LOC
// 5 intentional errors marked with ERROR comments

// ============================================
// Section 1: Structs and basic operations
// ============================================

#[derive(Debug, Clone, Copy)]
struct Vec2 {
    x: i64,
    y: i64,
}

#[derive(Debug, Clone, Copy)]
struct Vec3 {
    x: i64,
    y: i64,
    z: i64,
}

#[derive(Debug, Clone, Copy)]
struct Rect {
    x: i64,
    y: i64,
    w: i64,
    h: i64,
}

#[derive(Debug)]
struct Stats {
    min: i64,
    max: i64,
    sum: i64,
    count: i64,
}

fn vec2_new(x: i64, y: i64) -> Vec2 {
    Vec2 { x, y }
}

fn vec2_add(a: Vec2, b: Vec2) -> Vec2 {
    Vec2 { x: a.x + b.x, y: a.y + b.y }
}

fn vec2_dot(a: Vec2, b: Vec2) -> i64 {
    a.x * b.x + a.y * b.y
}

// ERROR 4: Wrong operator — should be * not +
fn vec2_scale(v: Vec2, s: i64) -> Vec2 {
    Vec2 { x: v.x + s, y: v.y + s }
}

fn vec2_magnitude_sq(v: Vec2) -> i64 {
    v.x * v.x + v.y * v.y
}

fn vec3_new(x: i64, y: i64, z: i64) -> Vec3 {
    Vec3 { x, y, z }
}

fn vec3_add(a: Vec3, b: Vec3) -> Vec3 {
    Vec3 { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z }
}

fn vec3_dot(a: Vec3, b: Vec3) -> i64 {
    a.x * b.x + a.y * b.y + a.z * b.z
}

fn rect_area(r: &Rect) -> i64 {
    r.w * r.h
}

fn rect_perimeter(r: &Rect) -> i64 {
    2 * (r.w + r.h)
}

fn rect_contains(r: &Rect, px: i64, py: i64) -> bool {
    px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h
}

// ============================================
// Section 2: Enums and pattern matching
// ============================================

enum Shape {
    Circle(i64),
    Rectangle(i64, i64),
    Triangle(i64, i64),
}

enum Color {
    Red,
    Green,
    Blue,
    Yellow,
}

// ERROR 3: Non-exhaustive match — missing Triangle case
fn shape_area(s: &Shape) -> i64 {
    match s {
        Shape::Circle(r) => 3 * r * r,
        Shape::Rectangle(w, h) => w * h,
    }
}

fn color_code(c: &Color) -> i64 {
    match c {
        Color::Red => 1,
        Color::Green => 2,
        Color::Blue => 3,
        Color::Yellow => 4,
    }
}

fn color_is_primary(c: &Color) -> bool {
    match c {
        Color::Red => true,
        Color::Green => true,
        Color::Blue => true,
        Color::Yellow => false,
    }
}

// ============================================
// Section 3: Array algorithms
// ============================================

fn bubble_sort(arr: &mut Vec<i64>) {
    let n = arr.len();
    for i in 0..n {
        for j in 0..n - i - 1 {
            if arr[j] > arr[j + 1] {
                arr.swap(j, j + 1);
            }
        }
    }
}

fn find_max(arr: &[i64]) -> i64 {
    let mut current = arr[0];
    for i in 1..arr.len() {
        // ERROR 2: Wrong variable — should be current, not max_val
        if arr[i] > max_val {
            current = arr[i];
        }
    }
    current
}

fn find_min(arr: &[i64]) -> i64 {
    let mut result = arr[0];
    for i in 1..arr.len() {
        if arr[i] < result {
            result = arr[i];
        }
    }
    result
}

fn array_sum(arr: &[i64]) -> i64 {
    let mut total: i64 = 0;
    for val in arr {
        total += val;
    }
    total
}

fn compute_stats(arr: &[i64]) -> Stats {
    let mut s = Stats { min: arr[0], max: arr[0], sum: 0, count: arr.len() as i64 };
    for &val in arr {
        s.sum += val;
        if val < s.min {
            s.min = val;
        }
        if val > s.max {
            s.max = val;
        }
    }
    s
}

// ============================================
// Section 4: Math functions
// ============================================

fn fibonacci(n: i64) -> i64 {
    if n <= 0 {
        return 0;
    }
    if n == 1 {
        return 1;
    }
    let mut a: i64 = 0;
    let mut b: i64 = 1;
    for _ in 2..=n {
        let temp = a + b;
        a = b;
        b = temp;
    }
    b
}

fn factorial(n: i64) -> i64 {
    if n <= 1 {
        return 1;
    }
    let mut result: i64 = 1;
    for i in 2..=n {
        result *= i;
    }
    result
}

fn is_prime(n: i64) -> bool {
    if n < 2 {
        return false;
    }
    if n == 2 {
        return true;
    }
    let mut i: i64 = 2;
    while i * i <= n {
        if n % i == 0 {
            return false;
        }
        i += 1;
    }
    true
}

fn gcd(mut a: i64, mut b: i64) -> i64 {
    while b != 0 {
        let temp = b;
        b = a % b;
        a = temp;
    }
    a
}

// ERROR 5: Returns wrong variable — should return result, not a
fn power(base: i64, exp: i64) -> i64 {
    let mut result: i64 = 1;
    for _ in 0..exp {
        result *= base;
    }
    a
}

fn abs_val(x: i64) -> i64 {
    if x < 0 { -x } else { x }
}

fn clamp_val(x: i64, lo: i64, hi: i64) -> i64 {
    if x < lo {
        return lo;
    }
    if x > hi {
        return hi;
    }
    x
}

// ============================================
// Section 5: String utilities
// ============================================

fn count_digits(n: i64) -> i64 {
    if n == 0 {
        return 1;
    }
    let mut count: i64 = 0;
    let mut val = abs_val(n);
    while val > 0 {
        count += 1;
        val /= 10;
    }
    count
}

fn sum_digits(n: i64) -> i64 {
    let mut total: i64 = 0;
    let mut val = abs_val(n);
    while val > 0 {
        total += val % 10;
        val /= 10;
    }
    total
}

// ============================================
// Section 6: Geometry helpers
// ============================================

fn manhattan_distance(x1: i64, y1: i64, x2: i64, y2: i64) -> i64 {
    abs_val(x2 - x1) + abs_val(y2 - y1)
}

fn triangle_perimeter(a: i64, b: i64, c: i64) -> i64 {
    a + b + c
}

// ERROR 1: Missing mut — area needs to be mutable
fn compute_area(w: i64, h: i64) -> i64 {
    let area = w * h;
    area = area;
    area
}

fn is_valid_triangle(a: i64, b: i64, c: i64) -> bool {
    a + b > c && b + c > a && a + c > b
}

// ============================================
// Section 7: Main
// ============================================

fn main() {
    // Vec2 tests
    let v1 = vec2_new(3, 4);
    let v2 = vec2_new(1, 2);
    let v3 = vec2_add(v1, v2);
    println!("{}", v3.x);
    println!("{}", v3.y);

    let dot = vec2_dot(v1, v2);
    println!("{}", dot);

    let scaled = vec2_scale(v1, 2);
    println!("{}", scaled.x);

    // Vec3 tests
    let u1 = vec3_new(1, 2, 3);
    let u2 = vec3_new(4, 5, 6);
    let u3 = vec3_add(u1, u2);
    println!("{}", u3.x);

    // Rect tests
    let r = Rect { x: 0, y: 0, w: 10, h: 5 };
    println!("{}", rect_area(&r));
    println!("{}", rect_perimeter(&r));

    // Math tests
    println!("{}", fibonacci(10));
    println!("{}", factorial(5));
    println!("{}", gcd(48, 18));

    // Prime test
    let mut prime_count = 0;
    for i in 2..50 {
        if is_prime(i) {
            prime_count += 1;
        }
    }
    println!("{}", prime_count);

    // Stats
    println!("{}", abs_val(-42));
    println!("{}", clamp_val(150, 0, 100));
    println!("{}", count_digits(12345));
    println!("{}", sum_digits(12345));

    // Geometry
    println!("{}", manhattan_distance(0, 0, 3, 4));
    println!("{}", triangle_perimeter(3, 4, 5));

    // Color
    println!("{}", color_code(&Color::Red));

    // Area
    let a = compute_area(6, 7);
    println!("{}", a);

    println!("benchmark done");
}
