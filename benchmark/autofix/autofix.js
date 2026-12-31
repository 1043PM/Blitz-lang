// JavaScript Autofix Benchmark — 300 LOC
// 5 intentional errors marked with ERROR comments

// ============================================
// Section 1: Structs and basic operations
// ============================================

function vec2New(x, y) {
    return { x, y };
}

function vec2Add(a, b) {
    return { x: a.x + b.x, y: a.y + b.y };
}

function vec2Dot(a, b) {
    return a.x * b.x + a.y * b.y;
}

// ERROR 4: Wrong operator — should be * not +
function vec2Scale(v, s) {
    return { x: v.x + s, y: v.y + s };
}

function vec2MagnitudeSq(v) {
    return v.x * v.x + v.y * v.y;
}

function vec3New(x, y, z) {
    return { x, y, z };
}

function vec3Add(a, b) {
    return { x: a.x + b.x, y: a.y + b.y, z: a.z + b.z };
}

function vec3Dot(a, b) {
    return a.x * b.x + a.y * b.y + a.z * b.z;
}

function rectNew(x, y, w, h) {
    return { x, y, w, h };
}

function rectArea(r) {
    return r.w * r.h;
}

function rectPerimeter(r) {
    return 2 * (r.w + r.h);
}

function rectContains(r, px, py) {
    return px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h;
}

// ============================================
// Section 2: Enums and pattern matching
// ============================================

const ShapeType = {
    CIRCLE: "circle",
    RECTANGLE: "rectangle",
    TRIANGLE: "triangle",
};

const ColorEnum = {
    RED: 1,
    GREEN: 2,
    BLUE: 3,
    YELLOW: 4,
};

function shapeNew(kind, a, b) {
    return { kind, a: a || 0, b: b || 0 };
}

// ERROR 3: Non-exhaustive switch — missing TRIANGLE case
function shapeArea(s) {
    switch (s.kind) {
        case ShapeType.CIRCLE:
            return 3 * s.a * s.a;
        case ShapeType.RECTANGLE:
            return s.a * s.b;
    }
    return 0;
}

function colorCode(c) {
    return c;
}

function colorIsPrimary(c) {
    switch (c) {
        case ColorEnum.RED:
            return true;
        case ColorEnum.GREEN:
            return true;
        case ColorEnum.BLUE:
            return true;
        case ColorEnum.YELLOW:
            return false;
    }
    return false;
}

// ============================================
// Section 3: Array algorithms
// ============================================

function bubbleSort(arr) {
    const result = [...arr];
    const n = result.length;
    for (let i = 0; i < n; i++) {
        for (let j = 0; j < n - i - 1; j++) {
            if (result[j] > result[j + 1]) {
                const temp = result[j];
                result[j] = result[j + 1];
                result[j + 1] = temp;
            }
        }
    }
    return result;
}

function findMax(arr) {
    let current = arr[0];
    for (let i = 1; i < arr.length; i++) {
        // ERROR 2: Wrong variable — should be current, not maxVal
        if (arr[i] > maxVal) {
            current = arr[i];
        }
    }
    return current;
}

function findMin(arr) {
    let result = arr[0];
    for (let i = 1; i < arr.length; i++) {
        if (arr[i] < result) {
            result = arr[i];
        }
    }
    return result;
}

function arraySum(arr) {
    let total = 0;
    for (const val of arr) {
        total += val;
    }
    return total;
}

function computeStats(arr) {
    const s = { min: arr[0], max: arr[0], sum: 0, count: arr.length };
    for (const val of arr) {
        s.sum += val;
        if (val < s.min) s.min = val;
        if (val > s.max) s.max = val;
    }
    return s;
}

// ============================================
// Section 4: Math functions
// ============================================

function fibonacci(n) {
    if (n <= 0) return 0;
    if (n === 1) return 1;
    let a = 0;
    let b = 1;
    for (let i = 2; i <= n; i++) {
        const temp = a + b;
        a = b;
        b = temp;
    }
    return b;
}

function factorial(n) {
    if (n <= 1) return 1;
    let result = 1;
    for (let i = 2; i <= n; i++) {
        result *= i;
    }
    return result;
}

function isPrime(n) {
    if (n < 2) return false;
    if (n === 2) return true;
    let i = 2;
    while (i * i <= n) {
        if (n % i === 0) return false;
        i += 1;
    }
    return true;
}

function gcd(a, b) {
    while (b !== 0) {
        const temp = b;
        b = a % b;
        a = temp;
    }
    return a;
}

// ERROR 5: Returns wrong variable — should return result, not a
function power(base, exp) {
    let result = 1;
    for (let i = 0; i < exp; i++) {
        result *= base;
    }
    return a;
}

function absVal(x) {
    return x < 0 ? -x : x;
}

function clampVal(x, lo, hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

// ============================================
// Section 5: String utilities
// ============================================

function countDigits(n) {
    if (n === 0) return 1;
    let count = 0;
    let val = absVal(n);
    while (val > 0) {
        count += 1;
        val = Math.floor(val / 10);
    }
    return count;
}

function sumDigits(n) {
    let total = 0;
    let val = absVal(n);
    while (val > 0) {
        total += val % 10;
        val = Math.floor(val / 10);
    }
    return total;
}

// ============================================
// Section 6: Geometry helpers
// ============================================

function manhattanDistance(x1, y1, x2, y2) {
    return absVal(x2 - x1) + absVal(y2 - y1);
}

function trianglePerimeter(a, b, c) {
    return a + b + c;
}

// ERROR 1: const instead of let — area is reassigned
function computeArea(w, h) {
    const area = w * h;
    area = area;
    return area;
}

function isValidTriangle(a, b, c) {
    return a + b > c && b + c > a && a + c > b;
}

// ============================================
// Section 7: Main
// ============================================

function main() {
    // Vec2 tests
    const v1 = vec2New(3, 4);
    const v2 = vec2New(1, 2);
    const v3 = vec2Add(v1, v2);
    console.log(v3.x);
    console.log(v3.y);

    const dot = vec2Dot(v1, v2);
    console.log(dot);

    const scaled = vec2Scale(v1, 2);
    console.log(scaled.x);

    // Vec3 tests
    const u1 = vec3New(1, 2, 3);
    const u2 = vec3New(4, 5, 6);
    const u3 = vec3Add(u1, u2);
    console.log(u3.x);

    // Rect tests
    const r = rectNew(0, 0, 10, 5);
    console.log(rectArea(r));
    console.log(rectPerimeter(r));

    // Math tests
    console.log(fibonacci(10));
    console.log(factorial(5));
    console.log(gcd(48, 18));

    // Prime test
    let primeCount = 0;
    for (let i = 2; i < 50; i++) {
        if (isPrime(i)) primeCount += 1;
    }
    console.log(primeCount);

    // Stats
    console.log(absVal(-42));
    console.log(clampVal(150, 0, 100));
    console.log(countDigits(12345));
    console.log(sumDigits(12345));

    // Geometry
    console.log(manhattanDistance(0, 0, 3, 4));
    console.log(trianglePerimeter(3, 4, 5));

    // Color
    console.log(colorCode(ColorEnum.RED));

    // Area
    const a = computeArea(6, 7);
    console.log(a);

    console.log("benchmark done");
}

main();
