#!/usr/bin/env bash
# What a diagnostic says to write compiles where it is written (#2265).
#
# E_COALESCE_VOID said to consume a Result "as a bare statement", which is E_UNUSED_RESULT, and E_PRINT_ARG sent
# a Result to an f-string, which refuses it. Each row below is a statement that is refused, with what stands
# between backticks in the text that its author reads: a form is written in the statement's place and must
# compile, and run: what it prints there stands behind it. What the text only names has its reason, and what it says to
# write is in a program of the row. The texts are
# read as the compiler prints them, so one that comes to say something else fails here until its row says how to
# follow it, and so does a row whose form the text no longer has.
#
# Every text of src/ with something in backticks is one of four, whatever the name that holds it. A row reads it.
# Or it gives no advice: no clause of it begins with a word that can be an order, it speaks of no form, and what it
# quotes is names. An order INSIDE a clause is seen by its `must`, and by nothing else: "in this body you write `pub`"
# counts as no advice. Or another test follows it (FOLLOWED_IN). Or it is in NOT_FOLLOWED, by its mark, so a new text
# brings its row, and so does one that is changed. In doubt a text is there. The conversions of E_ARG_TYPE and
# E_INT_CONVERT are followed by api_test_advice_followed.sh, and are there all the same. Advice in words alone, with
# nothing in backticks, is not looked at.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_hints.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
cat > ask.py <<'ASK'
import collections, glob, hashlib, os, re, subprocess, sys

COMPILER, REPO = sys.argv[1:3]
# DEBT(hints-not-followed): these texts of src/ may say what to write and have no row, so nothing asks whether it compiles. Each is its
# mark, by file: six digits of its hash. A text that is changed has another mark, and so asks for its row.
NOT_FOLLOWED = {
    'cert_diff.blz': '155b01 18668f 64e5b9 7efa54 9ed897 d2df61',
    'cli_flags.blz': 'ebf501',
    'codegen.blz': '496ea9 7cc91f 8a2ffe 9635c1 9635c1 97f1f1 a0f7bf a49843 6c40de',
    'codegen_binop.blz': '2533af 3df721 7b6f2c 93a6ab c2d741',
    'codegen_compose.blz': '1e5a01',
    'codegen_extern_names.blz': '8d54bf',
    'codegen_function.blz': '27c26d 397ee6 edcba0',
    'codegen_generics.blz': 'c7d350',
    'codegen_invariant.blz': '2533af 50dd52 5e025e ca0cdf e79a84',
    'codegen_order.blz': '348083 f2f785',
    'codegen_schemata.blz': 'f312be',
    'codegen_spawn.blz': '40d9a1 993116 9ee395',
    'codegen_testblock.blz': '0d0153',
    'codegen_types.blz': '2aa248',
    'construct.blz': '075de6 0b7337 0c6544 0cb52e 18a1e2 1c341f 1e1c2e 2384ed 260b80 26b10f 29ec8f 319840 319b74 388289 39cdeb 426123 47d467 490f8b '
        '4ded2c 4ec4be 51a23f 53b833 579111 5872e2 5c985d 60006e 63f473 66c2c7 66d7ec 6b40fc 6b85d8 6bb551 6c6c7c 6c9696 6e9166 71cd2c '
        '71d7c6 73b741 74ea4b 7adf71 8465ac 866099 8e3d6b 8e8c8c 8ef122 9a84ed 9b0849 9fa2c6 af8918 afc2e7 b49021 b5b869 b837ed c5a3fe '
        'c67fba c7ff41 d266ca daf13c e31c2f ee3083 f33699 f5d8d6 f60c3c',
    'contract_verifier.blz': '02b0cd 525d33',
    'diag_ablate.blz': '752431',
    'doc_emit.blz': '08d3e6 0d184d 1ded20 2c9e8f da34c9 e8cf57',
    'error_kinds.blz': 'd5c28e',
    'fleet.blz': '31c69e bef792 c88cc3',
    'foreign_prior.blz': '015355 078b34 0bc7f4 0c41da 0d77fc 0dd778 0f8ea9 12ae5d 12f31d 1455f5 156653 16cce9 17db7f 18cca5 1ab51d 1b887a 1cb916 1d3167 '
        '21de9b 21f8b8 23b50e 23e18d 268d25 2c4d24 3cf3b9 3ef772 44f7fd 472e37 48e87a 491844 4a6e81 4aee3f 52f563 555055 57fba6 59dc2f '
        '5f3f66 610c47 614bab 6377f4 66320c 68c4d8 69155f 695d4f 6ad107 6fb50f 715654 71c31c 735353 757f9d 75fee8 794836 7a18b9 8a58bd '
        '8b9358 8c2c3a 917b01 9598e8 95a96b 978eb4 979597 9b52b1 9db54f a1bdcc a52dd5 a5a4e7 a5fc9e aa0ace af5676 b1d69e b4c582 b87f43 '
        'b9876d b9c3ca c66aa7 c86fcf cadd56 cbe27b cd9f16 d2fb6f d5180b da98b5 db7ae4 dd047c dd0c13 dd0f7b de9d2e e11cfc e3b30e e632bb '
        'e65e4a eaf92e eb9f71 f25408 f31693 f46990 f50e0f ff7f92',
    'grant.blz': '20d311 3be4bc 3c74df 6557f6 a9d750 d39c37 d39c37',
    'graph.blz': '5d117c c99d38 f1dc8c',
    'graph_query.blz': 'a11576',
    'graph_surface.blz': '334587',
    'lc_local.blz': '0e4ce9 1ff5e2 5b7bdf 64b62b 6d8f10 6ec678 80b29b 9245f7 9adeee da5198 eb9d2a',
    'lc_model.blz': '0b076b 0bb6ec 23ad1e 5a1d0a 5f3e20',
    'lc_text.blz': '004300 06e1f3 0ea4b1 1d90a0 279349 28188a 404e0a 4a7e31 4dc3be 51e123 5c0ecf 5cc8fb 65785a 79ac0c 8a9d3d 8e2855 96998a 98dd21 '
        'b58f52 b939cb c60659 d1f34a ea9e8d f80fdc fd20d0',
    'lc_told.blz': '8112cf',
    'lc_unkept.blz': '146895 6ed2b5',
    'lcm_ways.blz': '535b3b 5a1d0a 72b941',
    'lexer.blz': '2093fe 260480 2755ac 2967e7 29db0e 2e668d 360b71 360b71 380b10 3fa8bb 42865a 5dd583 5e9361 648ad9 6bc6d7 6fbe4e 763a9b 78a604 '
        '7c9cde 83e96b a099ed a2b387 a516c1 b7dc62 b8bf71 c008ce c16275 d9ec6b dd9902 f20174',
    'lifetime_checker.blz': '08c90e 0eb53a 39483e 3b65a5 453be7 4addee 4c6e0f 5127d2 547064 5c89f8 606072 62c4ab 648660 65169c 7683c1 7c2162 7cd146 7d11fa '
        '7d2b2a 8114e6 8bb1c3 982cf2 9858fe 9c9585 b10912 b62455 bbf510 c3af17 c67b8c cb5767 eb9137 f82502 fae3aa',
    'main.blz': '0662c1 53849b d7b94f',
    'mutate.blz': '6478d7 83d72f 975ef3',
    'mutate_suite.blz': 'cd4921',
    'parser.blz': '01bec2 01ec90 043616 05d823 05d823 077e70 081dd6 08c90e 0921bb 0a438b 0c6d7d 0ccf9f 0d014c 0f0574 0fc086 1001b0 109856 10c113 '
        '145fdc 187da2 18966c 1bd579 1cc7af 1d328e 1f1e88 224c91 23c86a 23c86a 23c86a 2494f7 25cdb8 263c57 26d8da 2717d5 2c362b 2ca90b '
        '2df7ce 2edfe1 2edfe1 2efcd2 2fd087 2febc5 326396 35d468 398a2a 399c3e 3c0b7b 3d204b 3e9084 3eb4ea 3ede56 41767d 424718 42b41b '
        '43efac 441cb8 442154 445288 4698a8 48b4b7 4c487f 4c92b1 4de281 4de281 4e5f7a 50eaaf 5115a0 5116a7 5116a7 52bcd6 57362c 5810e0 '
        '5bb050 5bb050 5e29d7 5eb2e4 61cdbb 62559b 6536fd 6859ac 6bb4c8 72d91c 7c0ce3 7c977a 7f3b22 80be8b 810c2d 8c9ca9 8e6b29 90472b '
        '917838 96de83 9862c3 9862c3 98f0a5 994d5e 994d5e 994d5e 994d5e 9a3be6 9c25bd 9d2a1f 9f66f6 a6beb1 acbcb1 af5b92 af5d98 afac9a '
        'b091a9 b56abd b6ede4 bbfb94 be52eb bea78c c0b5a6 c219d5 c3381b c40559 c4e873 c75f95 cbf792 d0337e d0ede8 d12edb da3226 da7703 '
        'e0a45b e87bf2 ec642e ed8e2a f0220b f21c20 f23a22 f2b615 f5f00b f6da10 fa2950 faa366 fb9a5a fbb38a fbe70b ffc260',
    'parser_decl.blz': '287889 378740 3b9ab2 43395d 47bd83 506866 6e9408 72cb79 72cb79 732cc9 74fa0a 74fa0a 8a027a 8f75bf 9c3cbd acb6a3 b90146 ca613a '
        'cc581b ce1dd8 d0c4fe dab586 e530ad eb68a5',
    'parser_depth.blz': '920dbf',
    'parser_expr.blz': '0e9291 155abe 15ddda 1a8a89 202103 384ecf 4da84e 4ee53c 4ee53c 66c539 6859ac 6859ac 7a51a5 9d2a1f afeab1 c15004 cdd24f d1c8a9 '
        'd92174 e2d2cf f5f00b f6cc37',
    'parser_func.blz': '06a858 1e2090 236934 2496ee 51b48c 5f876a 616d88 61fc99 62fb87 6859ac 6ec6a3 8d5039 b59707 b63aa6 bc48bd c6e6d6',
    'pkg.blz': '0d9d8a a2ad17 b42c63',
    'pkg_cli.blz': '1d1706 3a4851 3a4851 baf9c3',
    'rejects.blz': 'b6fb0b fd22f3',
    'spec_lock.blz': '021336 127ed9 1690e7 8852ef 8fedd3 ac8637 b1c984 ccc17a ecce36',
    'tc_bounds.blz': '0687a0 08fcfb 13bcc1 1dd24e 2860bf 2d018c 2e53ec 3ad9ff 3d927d 44cb88 6a84e3 886d6e a8696c c1e62d c65f4f d66750 d6f2c0 e3b9b3',
    'tc_call.blz': '0182b8 0712ee 07ccd8 09916c 0fbe72 109b27 1772a7 183747 1d3c8a 2ae5df 2f22fb 34463b 38a2b2 3bee97 46e3de 480766 495b09 4caa1f '
        '6b0674 73b86d 774ec2 78913e 8a88cd 8c27be 92ddd2 a1fb66 a37a26 b3435e c13ed4 c1de8a c57dfe d36e8f d7719a da6d24 dd899c e62257 '
        'e62257 e62257 e62257 efcd66 fa1d21',
    'tc_callform.blz': '0de63a 120fd5 1b23d5 25f094 2eb597 4d0b73 8d7d2d',
    'tc_chain_slots.blz': '099d48 3106c9 43ea37 4c98fb 76dc40 97280b a2a9ec aa6c6b d499bd e6b000',
    'tc_clone.blz': '0c0684 0d2640 0e1d05 1b315e 30a85a 42a3fc 68e5f0 6986db b97764 c4145c cbd5bd cf2d14 cfdd9c d9cb91 e41f73 e6964a',
    'tc_closure.blz': '4b0bc0',
    'tc_closure_types.blz': '0e94fd 2766f0 46ac51 8069e7 de3981',
    'tc_cnames.blz': '07b00e 1fd0ca 4a5208 dc4020',
    'tc_compose.blz': '3744c9 770a6b',
    'tc_const.blz': '',
    'tc_copy.blz': '9e90bf',
    'tc_effects.blz': '09b8f8 2bfcc8 a97f09 bdad1a db360e',
    'tc_error_judge.blz': '33e4ef 3a9541 45bd5b 76896a 77633b 7fe48e 879759',
    'tc_error_kind.blz': '06073a 1a728b 261fb7 33f06b 58b4ef 639e11 6d1694 6d5ca6 977bb0 9e9bce a239d3 a752f7 b6496c',
    'tc_error_sets.blz': '2a54dc 2a54dc',
    'tc_failure.blz': '4f3073 8a1ce2',
    'tc_ffi.blz': '132a69 26a35c 2b15f8 2f7080 356ad5 417cda 4bc117 51941c 56832f 69ef18 6b4d27 6e54e8 6f4c9b 6f4c9b 73c808 7403c1 78915a 7c836b '
        '827f02 84bef9 86bbd8 90056c a54e9f adeb20 b5b13e c08b57 c520d4 c647fe ce2f02 d5393b de1f57 e29367 e759e4 e94e01 ee97ec fa5964',
    'tc_generated.blz': '0766e3 0d0f2c 19f520 1a8e6f 323773 6d1be9 729d42 7f60b6 90fcc1 9292df 973551 980af6 cda4cc e3e14d f59844',
    'tc_held.blz': '1dabf8 212fa5 4fd1da 5c1518 7a114e a9b71f bef699 e8401e',
    'tc_hints.blz': 'b9d355 ba9e32 f1d259',
    'tc_immutability.blz': '487b39',
    'tc_imports.blz': '1998d7 1a0671 2460bd 78becb 9ea131',
    'tc_intconv.blz': '0de63a 3a7d01 6c0e41 ac74c7 b11f4c c3c4e7 d26952 e2ec81 f577ee',
    'tc_kind_reads.blz': '1f8db4 85972f 95dc23 e9ccd4',
    'tc_members.blz': '08c7e9 19f520 1c2162 2f82d7 470be0 5cb6be 69fccf 712e01 76b322 79406d 998593 ce44c3 d6e671 e778cf fecd79',
    'tc_must_read.blz': '365343 48f194 a53283',
    'tc_operators.blz': '0c6c7c b5c97c ec9b85',
    'tc_overflow.blz': '0de63a 170296 890666 8c119e b67d4c ebc15a fa620e fc771d',
    'tc_pattern_names.blz': 'f83c65',
    'tc_protocols.blz': '1ff7c6 21ad65 250564 49428a 729e57 a29f9f a5cdd1 bf5d19 d23713 e076a8',
    'tc_result_fields.blz': '027704 192b4d 2aa491 4e43b8 647da9 7dcd59 81915a 8a666d cdee4a cf873e d38746 e0cae3 ef22a4',
    'tc_templates.blz': '1a09be 2a71c7 45c477 45c477 4f43f0 7bcadd',
    'tc_trace.blz': '7013ec 992cea a32005',
    'tc_transit.blz': '0de63a 76d627 993116 a5edb9 d27f19 d2ef6a',
    'tc_typenames.blz': '06088c 5ee81e ab5087 dc0fd8 faf7a9',
    'tc_typeresolve.blz': '2533af 2533af 6556d7 8540e5 a105bd c032cc c996f9 ea731d',
    'tc_unkept.blz': '2ea5f5 4d934b d373ea d7340e eb40ee',
    'tc_unknown_fn.blz': '1b23d5 1b23d5 1b23d5 1da9e9 309ad8 4e5f7a 718c9c 718c9c 7eb2f6 9b2d28 c7dd2b d01514 d57186 d57186 d57186 ffe35c',
    'tc_unreachable.blz': 'a5e79a d37be2',
    'tc_valuepos.blz': '06a00f 1f8f6e 24fbdb 251d23 2d49d3 48c7a2 54bf4e 55e2e6 579e81 5f800b 6b48dd 75e9f8 7629d9 99d924 a5879e a71caf b60ead c78dc5 '
        'd117f7 e66beb e94629 f50613',
    'testgen.blz': '34f51c d00aee e560ae',
    'testgen_args.blz': 'f4aecf',
    'testgen_machine.blz': '8a17c6 aa8e13',
    'typechecker.blz': '001730 00a270 07f554 0d3cf9 0e24a1 0f243d 11fe57 130553 135ed4 142e50 174ef2 188578 195fa2 2d84cb 3104dd 396bae 403de4 46a754 '
        '4d86bf 531da4 57a623 57a6c4 5e9021 615c18 61831c 661bad 6bd3b6 6e30a1 6e782c 76a89e 79bd86 7ddf0d 7df6c6 83adb0 850de6 886936 '
        '90391b 94283e 961b9e 9be119 9bf58d 9cb141 9d9aa9 9e6ce4 ab0871 ac35aa ae0ac7 aeafb2 b67686 b69d4d b73a50 b7c004 bb7070 c4cb7f '
        'c5ff70 cf9653 d6f2f6 d7771a dbf041 dd94d3 df0276 e0f01f e4ce5e e61e97 e7e864 eba125 f0dcd8 f4882d f646df fabbc4',
    'verifier.blz': '02b0cd 25a2e1 2f981e 6f1509 95746b 9c4a2b 9c8bfa a8bc22',
}
# These texts need a project of several files, or a compiler with no library, and another test has those: it asks for the text by the
# piece that stands here, and compiles what the text says to write.
FOLLOWED_IN = {
    'test/api_test_import_spelling.sh': ['For the one beside this file write `import "./', ' is a file of the package `', 'is a file of two projects here'],
    'test/api_test_library_place.sh': ['is a module of the standard library', "is missing its `.blz` extension", 'E_PRELUDE_MISSING', 'neither the folder of this compiler, `'],
    'test/api_test_extern_signature.sh': ['Take the `-w` out of BLITZ_CC'],
}
DECLS = '''enum PingError
    No
end
enum Kind
    A
    B
end
union Shape
    Dot(i64)
    Empty
end
struct Spot
    n: i64
end
machine Door
    state Closed
    state Open terminal
    on open: Closed -> Open
end
fn ping(ok: bool) -> Result<void>
    if ok return Ok() end
    return Error(PingError.No, "no")
end
fn get(n: i64) -> Result<i64>
    if n > 0 return Ok(n) end
    return Error(PingError.No, "no")
end
fn five() -> i64
    return 5
end
fn save(x: i64) -> Result<void>
    return ping(x > 0)
end
fn each(v: *Vec<i64>, f: fn(i64))
    f(v[0])
end
fn main()
    mut n: i64 = 1
    const c: i64 = 1
    const s: string = "a"
    const b: string = "b"
    const spot: Spot = Spot { n: 1 }
    const p: *Spot = &spot
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    mut flags: Vec<bool> = Vec.new(ambient, 4)
    flags.push(true)
    const k: Kind = Kind.A
    const shape: Shape = Shape.Dot(1)
    const door: Door = Door { state: Door.Closed }
    const x: f64 = 1.5
    println(f"{n}{c}{s}{b}{p.n}{v.length}{flags.length}{k}{x}{door.state}")
    match shape
        case Shape.Dot(d) => println(d)
        case Shape.Empty => println("none")
    end
    HERE
end
'''
# The same, where the statement stands in a function that gives a Result.
IN_RESULT = DECLS.replace('fn main()', 'fn work() -> Result<string> allocs').replace(
    '    HERE\nend\n', '    HERE\n    return Ok("a")\nend\nfn main()\n    println(work() ?? "b")\nend\n')
# In a function that gives an i64, where `?` has no Result to give its Error to, and the same one once it has.
IN_NUMBER = DECLS.replace('fn main()', 'fn work() -> i64 allocs').replace('    HERE\nend\n', '    HERE\n    return 1\nend\nfn main()\n    println(work())\nend\n')
TO_RESULT = (IN_NUMBER, IN_NUMBER.replace('-> i64 allocs', '-> Result<i64> allocs').replace('return 1\n', 'return Ok(1)\n').replace('println(work())', 'println(work() ?? 9)'))


def with_fn(*functions):
    """The program with more functions before `main`."""
    return DECLS.replace('fn main()', '\n'.join(functions) + '\nfn main()')


# A function that fails with a kind of each of two enums.
TWO_KINDS = with_fn('enum Two', '    A', 'end', 'fn load() -> Result<i64>', '    if five() > 9 return Error(Two.A, "a") end', '    return get(0)', 'end')
MAP = 'mut m: HashMap<string, Vec<i64>> = HashMap.new(ambient, 4)\n    m.insert("a", v)\n    '
OWN = ('    return f', '    mut arena = Arena.new(64 * 1024)\n    defer arena.destroy()\n    return f')
IMPORT_MATH = ('enum PingError\n', 'import "std/math.blz"\nenum PingError\n')
BROKEN = 'case Error(e) => return Error(LoadError.Broken, e)'
LOAD_ERROR = ('enum PingError\n', 'pub enum LoadError\n    Broken\nend\nenum PingError\n')
# (The signature, which the hint says to change with it.)
NAMED = [('load(h: *Kept) -> Result<i64>', 'load(h: *Kept) -> Result<i64, LoadError.Broken>')], [('load<T>(h: *T) -> Result<i64>', 'load<T>(h: *T) -> Result<i64, LoadError.Broken>')]
HELD = 'mut kept = Kept { r: get(1) }\n    println(load(&kept)?)'

def holding(*load):
    """The program with a struct that holds a Result, and a function that reads it."""
    return with_fn('pub struct Kept', '    r: Result<i64>', 'end', 'pub struct Words', '    r: Result<string>', 'end', *load, 'end')

P_ERROR = (('fn load', 'enum PError\n    CannotOpen\n    CannotRead\nend\nfn load'), ('Error("cannot open")', 'Error(PError.CannotOpen, "cannot open")'), ('Error("cannot read")', 'Error(PError.CannotRead, "cannot read")'))

def bare(*functions):
    """A program with these functions, and nothing else before `main`."""
    return '\n'.join(functions) + '\nfn main()\n    const n: i64 = 1\n    HERE\nend\n'

# Eight pigeons in seven holes: the arms cover every value, and a look through all of them would take too long.
AT = lambda p, h: f'k{7 * p + h}'
SEATED = [[(AT(p, h), 'A') for h in range(7)] for p in range(8)] + [[(AT(p, h), 'B'), (AT(q, h), 'B')] for h in range(7) for p in range(8) for q in range(p + 1, 8)]
PIGEONS = with_fn('enum Two', '    A', '    B', 'end', 'struct Seats', *(f'    k{i}: Two' for i in range(56)), 'end', 'fn number(s: Seats) -> i64', '    match s',
                  *('        case Seats { ' + ', '.join(f'{k}: Two.{m}' for k, m in arm) + f' }} => return {i}' for i, arm in enumerate(SEATED)), '    end', 'end')
NUMBERED = 'println(number(Seats { ' + ', '.join(f'k{i}: Two.B' for i in range(56)) + ' }))'

def allowing(line):
    """The change that puts an `allow` line under the imports."""
    return ('enum PingError\n', line + '\nenum PingError\n')

OS, PROCESS = 'import "std/os.blz"\n', 'import "std/process.blz"\n'
SAVED = 'mut f = File.openWrite(ambient, "out/a")?\n    f.close()?'
SAVED_X = 'mut f = File.openWrite(ambient, OS.getenv(ambient, "X"))?\n    f.close()?'
SAVED_STAR = SAVED.replace('out/a', 'a*b')
STARTED = 'mut run = Command.new(ambient, "/usr/bin/ls")\n    const out = run.run(ambient)?\n    println(out.stdout.length > 0)'
# (A distribution may have `ls` as a link out of /usr/bin, and a grant follows it. `locale` is the C library's own.)
STARTED_X = STARTED.replace('"/usr/bin/ls"', 'OS.getenv(ambient, "RUN")')
PUT = with_fn('fn put(x: *i64)', '    *x = 3', 'end')
# What the program names of a std/ file, and the file.
IMPORTS = {r'\bv\.(map|sort|filter)\(': 'std/iter.blz', r'\.fmod\(|\bx\.toInt\(|toInt_f64|\bn\.toFloat\(': 'std/math.blz'}


# Files of two other modules: a directory is one.
TIDY = 'import "near/gone.blz"\nfn Gone_destroy(self: *Gone)\n    println(self.n)\nend\npub fn made() -> Gone\n    return Gone { n: 1 }\nend\n'
NEAR = {
    'near/other.blz': 'fn hidden(x: i64)\n    println(x)\nend\npub fn seen(x: i64)\n    hidden(x)\nend\n',
    'near/gone.blz': '@derive(Destroy)\npub struct Gone\n    n: i64\nend\n',
    'far/tidy.blz': TIDY,
    'far/tidied.blz': TIDY.replace('fn Gone_destroy', 'pub fn Gone_destroy'),
    'deep/maker.blz': 'pub fn Doc_alloc(n: i64) -> i64\n    return n\nend\n',
    **{f'far/{kind.lower()}.blz': f'import "deep/maker.blz"\nstruct {kind}\n    n: i64\nend\npub fn made_up() -> i64\n    const d = {kind} {{ n: 4 }}\n    return Doc_alloc(d.n)\nend\n' for kind in ('Doc', 'Page')},
    'near/own.h': 'static inline i64 own_go(i64 n) { return __blitz_go(n); }\n',
    'near/num.h': 'typedef enum { Low, High } level;\ntypedef enum { Under = -1, Even } side;\n' + ''.join(
        f'static inline {c} own_{c.strip("_").lower()}({c} n) {{ return n; }}\n' for c in ('int', 'unsigned', 'long', 'ssize_t', 'size_t', 'float', 'double', '_Bool', 'level', 'side')),
}
for name, text in NEAR.items():
    os.makedirs(os.path.dirname(name), exist_ok=True)
    open(name, 'w').write(text)


def refusal(statement, decls=DECLS):
    """What the compiler says of @statement at the end of main, or '' where it compiles."""
    text = decls.replace('HERE', statement)
    needed = [path for name, path in IMPORTS.items() if re.search(name, text)]
    open('p.blz', 'w').write(''.join(f'import "{path}"\n' for path in needed) + text)
    p = subprocess.run([COMPILER, 'run', 'p.blz', 'p.c'], capture_output=True, text=True)
    if not p.returncode and '\n//? ' in open('p.c').read():
        # (A number that crosses to C is asked of the C compiler, as each build does.)
        p = subprocess.run(['bash', '-c', '. "$1/tools/cflags.sh"; BLZ_JUDGE="$2"; blz_extern_ask "" gcc p.c $BLZ_CSEM -I "$1/lib" -I .', 'ask', REPO, COMPILER], capture_output=True, text=True)
    out = re.sub(r'\x1b\[[0-9;]*m', '', p.stdout + p.stderr)
    out = '\n'.join(l for l in out.split('\n') if l.strip() and not l.startswith('note'))
    return out if p.returncode else ''


class Only(str):
    """In place of a form: the text mentions this and doesn't order it, for this reason."""


# The reasons that are looked at: a bare name, a type, what the refused program itself writes, a piece of what the row
# writes whole under another key.
NAME, TYPE, SAID, PART = map(Only, ('a name', 'a type', 'what the program writes', 'a piece of another form'))


def consumed(call, use, void=False):
    """Every form that consumes the Result of @call, a 1 that goes into @use, or a failure `no` where it is @void."""
    put = lambda text: use.replace('@', text) + ('' if void else '  //> 1')
    good, bad = ('', '  //> 1') if void else ('  //> 1', '')
    bound = lambda cond: f'const r = {call}\n    if {cond} println(1) end' + (bad if 'not' in cond else good)
    match = f'match {call}\n        case Ok(w) => println(w)\n        case Error(e) => println(e)\n    end  //> 1'
    if void:
        match = f'match {call}\n        case Ok => println(1)\n        case Error(e) => println(e)\n    end  //> no'
    return {'?': put(call + '?') + ('  //> exit 1: Fatal error propagating to main: no' if void else ''), '??': put(f'({call} ?? 3)'), 'match': match,
            'Ok(v)': match, 'Error(e)': match, '.ok': bound('r.ok'), 'r.ok': bound('r.ok'), 'not r.ok': bound('not r.ok'), 'if not r.ok': bound('not r.ok'),
            'const r = <call>': bound('r.ok')}


def some(forms, names):
    return {key: forms[key] for key in names.split('|')}


GET, PING = consumed('get(1)', 'println(@)'), consumed('ping(false)', '@', True)


def arms(of, *lines):
    return f'match {of}\n        ' + '\n        '.join(lines) + '\n    end'


# A generic that gives a pointer, one that gives a Result of nothing, and a Result of a pointer.
# The same with a composition, whose invariant names a state wrongly where the row says so.
PAIR = DECLS.replace('fn ping(', '''compose Pair(door: Door, back: Door)
    invariant: door.Closed or back.Closed or back.Open
end
fn ping(''', 1)
AT_FIRST = DECLS.replace('fn main()', '''generic fn at_first<T>(v: *Vec<T>) -> *T
    return v.data
end
generic fn keep<T>(x: T) -> Result<void>
    return ping(true)
end
fn may_have(n: i64) -> Result<*i64>
    if n > 0 return Ok(null) end
    return Error(PingError.No, "no")
end
fn main()''')
TWO_DEEP = DECLS.replace('HERE', 'mut one: *i64 = &n\n    const two: **i64 = &one\n    mut of = get(1)\n    const res: *Result<i64> = &of\n    HERE')
BUILDER = DECLS.replace('HERE', 'mut sb = StringBuilder.new(ambient, 8)\n    sb.append("abc")\n    HERE')
TOLD = 'struct Told\n    r: Result<i64>\nend\n' + DECLS
PAIRED = 'struct Two\n    a: i64\n    b: i64\nend\n' + DECLS
SIGNS = DECLS.replace('fn main()', 'const SIX = 6\nfn main()\n    const wide: u64 = 6')
EACH = 'v.iter().for_each(fn(w: i64)\n    HERE\n    end)'
REST = 'case _ => println(2)'

def lost(one, two, read='', of='r'):
    """A Result @one that is written over with @two; @read stands between the two."""
    first = 'mut r: Result<Told>' if one.startswith('Ok(Told') else 'mut r'
    return f'{first} = {one}\n    ' + (read + '\n    ' if read else '') + f'r = {two}\n    println({of}.ok)'


DEEP = 'Ok(Told { r: get(1) })', 'Ok(Told { r: get(2) })'


def read_first(one, two, of, more=''):
    """The ways to read the Result at @of, a 1, before it is written over; @more is what the program prints at its end."""
    way = lambda read: lost(one, two, read, of) + f'  //> 1 | true{more}'
    return {of + '?': way(f'println({of}?)'), of + ' ?? …': way(f'println({of} ?? 3)'), 'match': way(f'match {of}\n        case Ok(w) => println(w)\n        case Error(e) => println(e)\n    end'),
            of + '.ok': lost(one, two, f'println({of}.ok)', of) + f'  //> true | true{more}'}


def top(*lines):
    """The declarations with top-level constants: there, only what the compiler computes may stand."""
    return DECLS.replace('fn main()', '\n'.join(lines) + '\nfn main()')


def own(change, form):
    """An arena of the body's own: the two lines are in what @change writes, or in @form."""
    return {'*Arena': TYPE, '&arena': PART, 'defer arena.destroy()': PART, 'mut arena = Arena.new(64 * 1024)': (change, form) if change else form}


CREATED = 'mut arena = Arena.new(64 * 1024)\n        defer arena.destroy()\n        '
HAND = ('fn hand(n: i64, f: fn(i64))', '    f(n)', 'end', 'fn show(n: i64, f: fn(i64) -> string)', '    println(f(n))', 'end')
GIVE = ('fn Spot_up(self: *Spot)', '    self.n = self.n + 1', '    println(self.n)', 'end', 'fn give(n: i64) -> Result<Spot>', '    if n < 0 return Error(PingError.No, "no") end', '    return Ok(Spot { n: n })', 'end')
SHOWN = 'fn(x: i64) -> string return f"{x}" end'
HELD_TWO = ('struct Pack', '    n: i64', 'end')
SAME = 'const pack = Pack { n: 4 }\n    println(Pack_equal(&pack, &pack))'
SUPPLIED = {'ambient': NAME, '*Arena': TYPE, 'test': NAME, 'main': NAME}
SPEAKER = ('protocol Speaks', '    fn say(self: *Self) -> string', 'end', 'implement Speaks for Spot', '    fn say(self: *Spot) -> string', '        return f"{self.n}"', '    end', 'end')


ROOMS = ('struct Room', '    n: i64', '    door: Door', 'end')
ROOM = with_fn(*ROOMS).replace('HERE', 'const its = Room { n: 1, door: Door { state: Door.Closed } }\n    const q: *Room = &its\n    HERE')
MAKES = 'fn make(arena: *Arena) -> *Room'
C_TYPES = 'int', 'unsigned', 'long', 'ssize_t', 'size_t', 'float', 'double', '_Bool'
HANDLE = with_fn('struct Handle', '    fd: i64', '    tries: i64', 'end', '@release(h)', 'fn Handle_close(h: Handle)', '    println(h.fd)', 'end',
                 'fn make(n: i64) -> Handle', '    return Handle { fd: n, tries: 0 }', 'end')


def no_result(call, prints, use='println(w)', line='', form=''):
    """What a text offers where no `?` can stand, but for `??`: its row says where that goes. In place of the statement stands a `match` on @call, or in place of @line of the program."""
    match = arms(call, f'case Ok(w) => {use}', FAILED) + prints
    if line:
        match = ((line, arms(call, f'case Ok(w) => {use}', 'case Error(e) => return ' + ('false' if 'w ==' in use else '0'))), form + prints)
    return {'match': match, 'Ok(v)': match, 'Error(e)': match}


OK, FAILED = 'case Ok(w) => println(w)', 'case Error(e) => println(e)'
# (the statement, {what the text of its refusal has in backticks: what to write in its place, and behind `  //> ` what that prints, line by line;
# or why it is no form that it orders, `Only('...')`}). A pair in place of a form is a change of the declarations, `old` to `new`, or several,
# with the form. The third, where there is one, is the program around the statement.
ROWS = [
    # A top-level const: no `?`, no `??` and no call may stand in it, and it is declared with a type that holds it.
    *[('println(X)', dict.fromkeys('+-*/', NAME), top('const HALF: f64 = 2.5', 'const THIN: f32 = 2.5', line)) for line in (
        'const X = 5.5 % 2.0', 'const X: f64 = HALF % 2.0', 'const X = THIN % 2.0', 'const X = 2 % HALF', 'const X: i64 = HALF & 2', 'const X: i64 = 1 | HALF', 'const X: i64 = HALF << 2', 'const X: i64 = 1 + (HALF >> 1)')],
    *[('println(1)', {}, top('const YES: bool = true', 'const WORD: string = "ab"', line)) for line in (
        'const X: i64 = get(1)', 'const X: bool = get(1)', 'const X: string = get(1)', 'const X = get(1)', 'const X: i64 = get(1) + 1', 'const X: bool = YES and get(1)', 'const X: i64 = get(1)?',
        'const X: i64 = ping(get(1)) ?? 1', 'const X: string = f"{get(1)}"', 'const X: string = WORD.slice(0, 1)', 'const X: i64 = WORD["a"]', 'const X: i64 = WORD.length', 'const X = YES + 1', 'const X = WORD + "b"',
        'const X: bool = WORD == "b"', 'const X: bool = WORD < 3', 'const X: bool = YES and 5', 'const X: i64 = true', 'const X: Result<i64> = 5', 'const X: Spot = 5', 'const X: i64 = NOPE', 'const X: i64 = NOPE + 1',
        'const X = ambient', 'const X: i64 = 1 + ambient', 'const X = i64', 'const X = -i64', 'const X = Vec', 'const X = Spot', 'const X = get', 'const X = println', 'const X = Ok', 'const X = printf',
        'const X: u64 = 1 << 70', 'const X: i64 = 1 << 70', 'const X: i64 = -9223372036854775809')],
    ('println(1)', {'not': NAME}, top('const X: bool = not 5')),
    ('println(X > 3.1)', {'import "std/math.blz"': (('const X', 'import "std/math.blz"\nconst X'), 'println(X > 3.1)  //> true'), 'test': NAME}, 'const X = MATH_PI\n' + DECLS),
    *[('println(X)', {f': {wide}': ((f'X: {said}', f'X: {wide}'), f'println(X)  //> {prints}')}, top(f'const X: {said} = {value}')) for said, value, wide, prints in (
        ('i64', '1 << 63', 'u64', 9223372036854775808), ('u8', '300', 'i64', 300), ('u8', '-1', 'i64', -1), ('u64', '-1', 'i64', -1), ('i32', '-3000000000', 'i64', -3000000000), ('u32', '18446744073709551615', 'u64', 18446744073709551615))],
    *[('println(X)', {of: SAID, 'i64': ((f'FEW: {said}', 'FEW: i64'), f'println(X)  //> {prints}')}, top(f'const FEW: {said} = 200', f'const X = {of}')) for said, of, prints in (
        ('u8', 'FEW * 2', 400), ('u8', 'FEW * FEW', 40000), ('u64', 'FEW - 201', -1), ('u64', '-FEW', -200), ('u8', 'FEW << 4', 3200))],
    ('println(FEW * 2)', {'FEW * 2': SAID, 'i64': (('FEW: u8', 'FEW: i64'), 'println(FEW * 2)  //> 400')}, top('const FEW: u8 = 200')),
    ('println(X)', {'FEW + OFF': SAID, 'OFF': NAME, 'i64': (('FEW: u64', 'FEW: i64'), 'println(X)  //> 195')}, top('const FEW: u64 = 200', 'const OFF: i64 = -5', 'const X = FEW + OFF')),
    # No type holds the result, or none holds it and what it is computed from.
    *[('println(X)', dict.fromkeys(re.findall('`(.*?)`', of), SAID), top('const ALL: u64 = 18446744073709551615', 'const OFF: i64 = -5', 'const X = ' + of.replace('`', '').split(' of ')[-1])) for of in (
        '`ALL * 3`', '`ALL / 2 - 9999999999999999999`', '`OFF` of `ALL * OFF`', '`OFF - 9223372036854775807`')],
    # A `?` where the body around it has no Result: the text says what it asks first.
    ('println(get(1))', {**some(GET, '??|match|Ok(v)|Error(e)'), '?': (TO_RESULT, GET['?']), '-> Result<T>': TYPE}, IN_NUMBER),
    ('println(ping(true))', {**some(PING, '.ok|const r = <call>|if not r.ok'), '?': (TO_RESULT, 'ping(true)?'), '-> Result<T>': TYPE, 'Result<void>': TYPE, '??': NAME}, IN_NUMBER),
    ('println(get(1).unwrap())', {'.unwrap()': SAID, **some(GET, '??|match|Ok(v)|Error(e)'), '?': (TO_RESULT, GET['?']), '-> Result<T>': TYPE}, IN_NUMBER),
    ('if get(1) and true println(1) end', {'Result': NAME, **some(GET, '.ok|const r = <call>|r.ok|not r.ok|??'), '?': (TO_RESULT, GET['?']), '-> Result<T>': TYPE}, IN_NUMBER),
    ('if not ping(false) println(1) end', {'Result': NAME, **some(PING, '.ok|const r = <call>|r.ok|not r.ok'), '?': (TO_RESULT, 'ping(false)?  //> 9'), '-> Result<T>': TYPE}, IN_NUMBER),
    ('const r = get(1)', {**some(GET, '??|match|Ok(v)|Error(e)|r.ok'), '?': (TO_RESULT, GET['?']), '_ = <expr>': '_ = get(1)', '-> Result<T>': TYPE}, IN_NUMBER),
    ('const got: i64 = get(1)\n    println(got)', {
        'Result<i64>': TYPE, **some(GET, 'Ok(v)|Error(e)'), '-> Result<T>': TYPE, '?': (TO_RESULT, 'const got: i64 = get(1)?\n    println(got)  //> 1'),
        '??': 'const got: i64 = get(1) ?? 3\n    println(got)  //> 1', 'match': GET['match']}, IN_NUMBER),
    ('const w: i64 = s\n    println(w)', {
        's.toInt()': 'println(s.toInt() ?? 0)  //> 0', 'Result<i64>': TYPE, '?': (TO_RESULT, 'println(s.toInt()?)  //> 9'), '??': 'println(s.toInt() ?? 0)  //> 0', '-> Result<T>': TYPE}, IN_NUMBER),
    ('const w: f64 = s\n    println(w)', {
        's.toFloat()': 'println(s.toFloat() ?? 0.0)  //> 0', 'Result<f64>': TYPE, '?': (TO_RESULT, 'println(s.toFloat()?)  //> 9'), '??': 'println(s.toFloat() ?? 0.0)  //> 0', '-> Result<T>': TYPE}, IN_NUMBER),
    ('println(1)', {'.blz': NAME, '.': NAME, '..': NAME, './near/others.blz': SAID, 'import "std/math.blz"': (('import "./near/others.blz"\n', 'import "std/math.blz"\n'), 'println(n.max(2))  //> 2'),
        'import "helpers.blz"': (('import "./near/others.blz"\n', 'import "./near/other.blz"\n'), 'seen(1)  //> 1')}, 'import "./near/others.blz"\n' + DECLS),
    # A range's end that runs, and a name alone in parentheses.
    (arms('n', 'case (five()) ..= 9 => println(1)', REST), {'case _ if … >= five(…) =>': arms('n', 'case _ if n >= five() => println(1)', REST) + '  //> 2'}),
    (arms('spot', 'case Spot { n: (c) } => println(1)', REST), {'(c)': SAID, 'n': NAME, 'n: c': arms('spot', 'case Spot { n: c } => println(c)') + '  //> 1',
        'case … if x == c =>': arms('spot', 'case Spot { n: x } if x == c => println(x + 1)', REST) + '  //> 2'}),
    # Two numbers of two signs, neither of them a constant.
    ('println(n + wide)', {'n + wide': SAID, '-5 < 3': Only('what would be false'), '-5 + 3': Only('what would be false'),
        'const k: i64 = checked(<the u64 operand>)?': 'const k: i64 = checked(wide)?\n    println(n + k)  //> 7', 'wrapping(...)': 'const k: i64 = wrapping(wide)\n    println(n + k)  //> 7'}, SIGNS),
    # A Result that is written over before it is read, by where it stands and what it has in it.
    (lost('get(1)', 'get(2)'), {'_ = r': lost('get(1)', 'get(2)', '_ = r') + '  //> true', **read_first('get(1)', 'get(2)', 'r')}),
    (lost('get(1)', 'get(2)'), {'_ = r': lost('get(1)', 'get(2)', '_ = r') + '  //> true', **read_first('get(1)', 'get(2)', 'r'), '-> Result<T>': TYPE,
        'r?': (TO_RESULT, lost('get(1)', 'get(2)', 'println(r?)') + '  //> 1 | true')}, IN_NUMBER),
    (lost('ping(true)', 'ping(false)'), {'_ = r': lost('ping(true)', 'ping(false)', '_ = r') + '  //> false', 'r?': lost('ping(true)', 'ping(false)', 'r?') + '  //> false',
        'match': lost('ping(true)', 'ping(false)', 'match r\n        case Ok => println(1)\n        case Error(e) => println(e)\n    end') + '  //> 1 | false',
        'r.ok': lost('ping(true)', 'ping(false)', 'println(r.ok)') + '  //> true | false'}),
    (lost('Told { r: get(1) }', 'Told { r: get(2) }', of='r.r'), {
        '_ = r': lost('Told { r: get(1) }', 'Told { r: get(2) }', '_ = r', 'r.r') + '  //> true', **read_first('Told { r: get(1) }', 'Told { r: get(2) }', 'r.r')}, TOLD),
    (lost(*DEEP), {'r': NAME, '_ = r': lost(*DEEP, '_ = r') + '  //> true',
        'match': lost(*DEEP, 'match r\n        case Ok(t) => println(t.r ?? 3)\n        case Error(e) => println(e)\n    end') + '  //> 1 | true'}, TOLD),
    # A name that a pattern binds twice.
    ('match Two { a: 1, b: 2 }\n        case Two { a: x, b: x } => println(x)\n    end', {
        'b: <name>': 'match Two { a: 1, b: 2 }\n        case Two { a: x, b: y } => println(x + y)\n    end  //> 3', 'x': NAME}, PAIRED),
    # A pattern of another type than what it is compared with (T044), by what that is.
    (arms('true', 'case 3 => println(3)', REST), {'3': NAME, 'true': NAME, '==': NAME}),
    (arms('s', 'case b => println(3)', REST), {'case _ if s.eq(b) =>': arms('s', 'case _ if s.eq(b) => println(3)', REST) + '  //> 2', 'b': NAME, 's': NAME, '==': NAME}),
    (arms('s.slice(ambient, 0, 1)', 'case b => println(3)', REST), {
        'case _ if x.eq(b) =>': 'const x = s.slice(ambient, 0, 1)\n    ' + arms('x', 'case _ if x.eq(b) => println(3)', REST) + '  //> 2', 'match': NAME, 'b': NAME, 's.slice(ambient, 0, 1)': SAID, '==': NAME}),
    (arms('Told { r: get(1) }', 'case Told { r: 3 } => println(3)', REST), {
        'case Ok(v) =>': arms('Told { r: get(1) }', 'case Told { r } =>\n            match r\n                case Ok(v) => println(v)\n                case Error(e) => println(e)\n            end') + '  //> 1',
        'case Error(e) =>': PART, 'match': NAME, '3': NAME, '(Told { r: get(1) }).r': Only('the field, as the pattern reads it'), '==': NAME}, TOLD),
    (arms('Held { at: p }', 'case Held { at: 3 } => println(3)', REST), {
        'null': arms('Held { at: p }', 'case Held { at: null } => println(3)', REST) + '  //> 2', 'match': NAME, '*(Held { at: p }).at': 'match *(Held { at: p }).at\n        case Spot { n } => println(n)\n    end  //> 1',
        '3': NAME, '(Held { at: p }).at': Only('the field, as the pattern reads it'), '==': NAME}, 'struct Held\n    at: *Spot\nend\n' + DECLS),
    ('const q: Kind = checked(1) ?? Kind.A', {'Kind.B': 'const q: Kind = Kind.B\n    println(q == Kind.B)  //> true', '1': NAME}),
    # Two constants, or a constant and a value, that meet in a type which doesn't hold one of them.
    ('println(wide == SIX)', {'const SIX: u64 = 6': (('const SIX = 6', 'const SIX: u64 = 6'), 'println(wide == SIX)  //> true'),
        'wide == SIX': SAID, '-5 < 3': Only('what would be false'), '-5 + 3': Only('what would be false'), 'SIX': NAME}, SIGNS),
    ('println(BEFORE)', {'i64': (('const SIZE: u64', 'const SIZE: i64'), 'println(BEFORE)  //> false'),
        'OFF >= SIZE': Only('what the program writes, in the const above'), 'OFF': NAME}, DECLS.replace('fn main()', 'const OFF: i64 = -5\nconst SIZE: u64 = 10\nconst BEFORE: bool = OFF >= SIZE\nfn main()')),
    # A Result that nobody reads, or that is read as its value.
    ('const got: i64 = ping(false) ?? 0\n    println(got)', {
        'ping(false)?': 'ping(false)?  //> exit 1: Fatal error propagating to main: no', 'if const Error(e) = ping(false) … end': 'if const Error(e) = ping(false) println(e) end  //> no',
        '_ = ping(false)': '_ = ping(false)'}),
    ('ping(false)', {
        'ping(...)?': 'ping(false)?  //> exit 1: Fatal error propagating to main: no', 'const r: Result<void> = ping(...)': 'const r: Result<void> = ping(false)\n    println(r.ok)  //> false',
        '_ = ping(...)': '_ = ping(false)', 'PingError.No': NAME, 'r.ok': PING['r.ok']}),
    ('get(1)', {
        'get(...)?': 'println(get(1)?)  //> 1', 'const x = get(...) ?? <default>': 'const got = get(1) ?? 3\n    println(got)  //> 1',
        'match get(...)': GET['match'], 'case Ok(v) =>': GET['match'], 'case Error(msg) =>': GET['match'],
        '_ = get(...)': '_ = get(1)', '.value': NAME}),
    ('const r = get(1)', {**some(GET, '?|??|match|Ok(v)|Error(e)|r.ok'), '_ = <expr>': '_ = get(1)'}),
    ('defer ping(true)', {'defer': NAME, 'PingError.No': NAME, 'defer ping(...)?': 'defer ping(true)?', 'defer _ = ping(...)': 'defer _ = ping(true)'}),
    ('if get(1) and true println(1) end', {'Result': NAME, **some(GET, '.ok|const r = <call>|r.ok|not r.ok|?|??')}),
    ('if not ping(false) println(1) end', {'Result': NAME, **some(PING, '.ok|const r = <call>|r.ok|not r.ok|?')}),
    ('if get(1) println(1) end', {'if': NAME, 'elif': NAME, 'Result': NAME, 'r.ok': GET['r.ok']}),
    ('println(get(1) + 1)', {'Result': NAME, **some(GET, '?|??|match|Ok(v)|Error(e)')}),
    ('println(get(1))', some(GET, '?|??|match|Ok(v)|Error(e)')),
    ('println(f"{get(1)}")', some(GET, '?|??|match|Ok(v)|Error(e)')),
    ('println(ping(true))', {**some(PING, '?|.ok|const r = <call>|if not r.ok'), 'Result<void>': TYPE, '??': NAME}),
    ('println(f"{ping(true)}")', {**some(PING, '?|.ok|const r = <call>|if not r.ok'), 'Result<void>': TYPE, '??': NAME}),
    ('println(get(1).unwrap())', {'.unwrap()': SAID, **some(GET, '?|??|match|Ok(v)|Error(e)')}),
    ('ping(false).unwrap()', {'.unwrap()': SAID, 'Result<void>': TYPE, '??': NAME, **some(PING, '?|.ok|const r = <call>|if not r.ok')}),
    ('println(get(1).unwrap_or(3))', {'.unwrap_or(default)': Only('the name of elsewhere, which it refuses'), **some(GET, '?|??|match|Ok(v)|Error(e)')}),
    ('println(get(1).is_ok())', {'Result': NAME, '.is_ok()': SAID, **some(GET, '.ok|r.ok')}),
    ('println(get(1).is_err())', {'Result': NAME, '.is_err()': SAID, **some(GET, 'not r.ok')}),
    ('const got: i64 = get(1)\n    println(got)', {
        'Result<i64>': TYPE, **some(GET, 'Ok(v)|Error(e)'), '?': 'const got: i64 = get(1)?\n    println(got)  //> 1',
        '??': 'const got: i64 = get(1) ?? 3\n    println(got)  //> 1', 'match': GET['match']}),
    ('_ = five()', {'_ = <expr>': Only('what the program wrote'), 'const': 'const got = five()\n    println(got)  //> 5'}),
    ('println(n ?? 3)', {'??': 'println(n)  //> 1', 'Result<T>': 'println(get(n) ?? 3)  //> 1'}),
    ('each(&v, save)', {'save': NAME, 'fn(x) _ = save(x) end': 'each(&v, fn(x) _ = save(x) end)'}),
    # What an operator doesn't take.
    ('println(s + b)', {'a.concat(arena, b)': 'println(s.concat(ambient, b))  //> ab', 'f"{a}{b}"': 'println(f"{s}{b}")  //> ab'}),
    ('if s == b println(1) end', {'a.eq(b)': 'if s.eq(b) println(1) end', 'std/string.blz': Only('a file of the prelude')}),
    ('if s != b println(1) end', {'a.eq(b) == false': 'if s.eq(b) == false println(1) end  //> 1'}),
    ('if s < b println(1) end', {'a.cmp(b)': 'if s.cmp(b) < 0 println(1) end  //> 1'}),
    ('println(x % 2.0)', {'%': NAME, 'a.fmod(b)': 'println(x.fmod(2.0))  //> 1.5', 'std/math.blz': Only('the file to import, and the row does'), 'x.toInt()?': 'println(x.toInt()? % 2)  //> 1'}),
    ('println(x & 1)', {'x.toInt()?': 'println(x.toInt()? & 1)  //> 1'}),
    ('println(x & 1)', {'x.toInt()?': (TO_RESULT, 'println(x.toInt()? & 1)  //> 1'), '-> Result<T>': TYPE}, IN_NUMBER),
    ('println(narrow & 1)', {'w.toInt()?': 'const w: f64 = narrow\n    println(w.toInt()? & 1)  //> 1', 'const w: f64 = x': 'const w: f64 = narrow\n    println(w)  //> 1.5'}, DECLS.replace('HERE', 'const narrow: f32 = 1.5\n    HERE')),
    ('println(narrow % 2.0)', {'%': NAME, 'a.fmod(b)': 'const w: f64 = narrow\n    println(w.fmod(2.0))  //> 1.5', 'std/math.blz': Only('the file to import, and the row does'),
                               'w.toInt()?': 'const w: f64 = narrow\n    println(w.toInt()? % 2)  //> 1', 'const w: f64 = x': 'const w: f64 = narrow\n    println(w)  //> 1.5'}, DECLS.replace('HERE', 'const narrow: f32 = 1.5\n    HERE')),
    ('println(true + 1)', {'if': 'if true println(1) end  //> 1'}),
    ('if p and true println(1) end', {'p != null': 'if p != null and true println(1) end  //> 1'}),
    ('if n and true println(1) end', {'n != 0': 'if n != 0 and true println(1) end  //> 1'}),
    ('if n println(1) end', {'if': NAME, 'elif': NAME, 'n != 0': 'if n != 0 println(1) end  //> 1'}),
    ('if p println(1) end', {'if': NAME, 'elif': NAME, 'p != null': 'if p != null println(1) end  //> 1'}),
    ('println(p < p)', {'==': 'println(p == p)  //> true', '!=': 'println(p != p)  //> false', 'null': 'println(p == null)  //> false', 'p + n': 'println((p + n) == p)  //> false',
                        'p - n': 'println((p - n) == p)  //> false', 'Vec': NAME, 'v[i]': 'println(v[0] < v[0])  //> false', 'i64': NAME}),
    ('println(spot == spot)', {'@derive(Equal)': PART, 'Spot': NAME, 'a.equal(&b)': (
        ('struct Spot', '@derive(Equal)\nstruct Spot'), 'println(spot.equal(&spot))  //> true')}),
    ('println(shape == shape)', {'match': arms('shape', 'case Shape.Dot(d) => println(d)', REST) + '  //> 1', '.tag': 'println(shape.tag == shape.tag)  //> true'}),
    ('println(door == door)', {'a.state == b.state': 'println(door.state == door.state)  //> true'}),
    # (With `!=` the form asks what the operator asked.)
    ('println(door != door)', {'a.state != b.state': 'println(door.state != door.state)  //> false'}),
    ('println(spot != spot)', {'@derive(Equal)': PART, 'Spot': NAME, 'a.equal(&b) == false': (
        ('struct Spot', '@derive(Equal)\nstruct Spot'), 'println(spot.equal(&spot) == false)  //> false')}),
    ('println(flags.iter().sum())', {
        'sum()': SAID, '.any(fn(b) -> bool return b end)': 'println(flags.iter().any(fn(b) -> bool return b end))  //> true',
        '.filter(fn(b) -> bool return b end).count()': 'println(flags.iter().filter(fn(b) -> bool return b end).count())  //> 1'}),
    # What has no text.
    ('println(spot)', {'println(f"{spot}")': (('struct Spot', '@derive(Show)\nstruct Spot'), 'println(f"{spot}")  //> Spot { n: 1 }')}),
    ('println(p)', {'println(f"{p}")': (('struct Spot', '@derive(Show)\nstruct Spot'), 'println(f"{p}")  //> Spot { n: 1 }')}),
    ('println(v)', {'.length': 'println(v.length)  //> 1', '.capacity': 'println(v.capacity)  //> 4', 'v[i]': 'println(v[0])  //> 1'}),
    ('println(f"{v}")', {'.length': 'println(f"{v.length}")  //> 1', '.capacity': 'println(f"{v.capacity}")  //> 4', 'v[i]': 'println(f"{v[0]}")  //> 1'}),
    ('println(shape)', {'match': arms('shape', 'case Shape.Dot(d) => println(d)', REST) + '  //> 1'}),
    ('println(f"{shape}")', {'match': arms('shape', 'case Shape.Dot(d) => println(d)', REST) + '  //> 1'}),
    ('println(door)', {'.state': 'println(door.state)  //> Closed', 'match': arms('door', 'case Door { state: Door.Open } => println(1)', REST) + '  //> 2'}),
    ('const q: *i64 = &n\n    println(q)', {'raw(p[0])': 'const q: *i64 = &n\n    println(raw(q[0]))  //> 1'}),
    # (What is behind a pointer is read from it: a field, a state, a variant.)
    ('const q: *Vec<i64> = &v\n    println(q)', {'p.length': 'const q: *Vec<i64> = &v\n    println(q.length)  //> 1', 'p.capacity': 'const q: *Vec<i64> = &v\n    println(q.capacity)  //> 4'}),
    ('const q: *Shape = &shape\n    println(q)', {'match': NAME, 'match raw(p[0])': 'const q: *Shape = &shape\n    ' + arms('raw(q[0])', 'case Shape.Dot(d) => println(d)', REST) + '  //> 1'}),
    ('const q: *Door = &door\n    println(q)', {'p.state': 'const q: *Door = &door\n    println(q.state)  //> Closed'}),
    ('println(ambient)', {'Arena': NAME}),
    ('println(two)', {'const q = raw(p[0])': 'const q = raw(two[0])\n    println(raw(q[0]))  //> 1', 'q': 'const q = raw(two[0])\n    println(raw(q[0]))  //> 1'}, TWO_DEEP),
    ('println(res)', {'const r = raw(p[0])': 'const r = raw(res[0])\n    println(r?)  //> 1', '?': 'const r = raw(res[0])\n    println(r?)  //> 1', '??': 'const r = raw(res[0])\n    println(r ?? 3)  //> 1',
                      'match': 'const r = raw(res[0])\n    ' + arms('r', OK, FAILED) + '  //> 1', 'Ok(v)': 'const r = raw(res[0])\n    ' + arms('r', OK, FAILED) + '  //> 1', 'Error(e)': 'const r = raw(res[0])\n    ' + arms('r', OK, FAILED) + '  //> 1'}, TWO_DEEP),
    # (A struct of std/ takes no `@derive`.)
    ('println(sb)', {'@derive': NAME, '.length': 'println(sb.length)  //> 3', '.capacity': 'println(sb.capacity)  //> 64', 'StringBuilder.build': 'println(sb.build())  //> abc'}, BUILDER),
    ('println(f"{sb}")', {'@derive': NAME, '.length': 'println(f"{sb.length}")  //> 3', '.capacity': 'println(f"{sb.capacity}")  //> 64', 'StringBuilder.build': 'println(f"{sb.build()}")  //> abc'}, BUILDER),
    ('println("n:", n)', {'println(f"n: {n}")': 'println(f"n: {n}")  //> n: 1', 'print(...)': 'print("n:")\n    println(n)  //> n:1', 'println(...)': 'print("n:")\n    println(n)  //> n:1'}),
    # A function where a value goes, and a value where a function does.
    ('each(&v, n)', {
        'fn(a) <what it does> end': 'each(&v, fn(a) println(a + 1) end)  //> 2'}),
    ('each(&v, twice)', {'twice': NAME, 'fn(x) twice(x) end': 'each(&v, fn(x) twice(x) end)'}, with_fn('fn twice(x: i64) -> string', '    return "a"', 'end')),
    ('println(v.map(Shape.Dot(1)).length)', {'fn(a) return <value> end': 'println(v.map(fn(a) return a > 1 end).length)  //> 1'}),
    ('println(v.map(Shape.Dot).length)', {
        'Shape.Dot': NAME, 'Shape.Dot(<i64>)': 'const w = Shape.Dot(3)\n    println(w.tag == Shape.Dot)  //> true', 's.tag == Shape.Dot': 'println(shape.tag == Shape.Dot)  //> true',
        'fn(x) return Shape.Dot(x) end': 'println(v.map(fn(x) return Shape.Dot(x) end).length)  //> 1'}),
    # A value, its address, and a pointer.
    ('byval(p)', {'*Spot': (('byval(x: Spot)', 'byval(x: *Spot)'), 'byval(p)  //> 1')}, with_fn('fn byval(x: Spot)', '    println(x.n)', 'end')),
    ('byref(spot)', {'&x': 'byref(&spot)  //> 1', 'Arena': NAME}, with_fn('fn byref(x: *Spot)', '    println(x.n)', 'end')),
    ('const q: *i64 = p\n    println(q == null)', {
        'Spot': NAME, 'i64': NAME, '*i64': 'const q: *i64 = &n\n    println(q == null)  //> false', '*Spot': 'const q: *Spot = p\n    println(q == null)  //> false',
        'ptr': 'const q: ptr = p\n    println(q == null)  //> false'}),
    ('takes(Arena.new(64))', {
        '*Arena': TYPE, 'Arena.new(64)': SAID, 'Arena': NAME, 'mut a = Arena.new(64)': 'mut a = Arena.new(64)\n    defer a.destroy()\n    takes(&a)  //> ab',
        'defer a.destroy()': PART, '&a': PART}, with_fn('fn takes(a: *Arena)', '    println("a".concat(a, "b"))', 'end')),
    ('const q: *Spot = &Spot\n    println(q.n)', {
        '&Spot': SAID, 'const v: Spot = <value>': 'const v: Spot = Spot { n: 2 }\n    const q: *Spot = &v\n    println(q.n)  //> 2', '&v': PART, '&': NAME}),
    ('const q: *Kind = &Kind.B\n    println(q == null)', {
        '&Kind.B': SAID, 'Kind': NAME, 'const v = Kind.B': 'const v = Kind.B\n    const q: *Kind = &v\n    println(q == null)  //> false', '&v': PART, '&': NAME}),
    # A type that the value doesn't have.
    ('const r: Result<i64> = 3\n    println(r.ok)', {
        'Ok(...)': 'const r: Result<i64> = Ok(3)\n    println(r.ok)  //> true', 'Error(PingError.No, "why")': 'const r: Result<i64> = Error(PingError.No, "why")\n    println(r.ok)  //> false'}),
    ('const r: Result<void> = 3\n    println(r.ok)', {
        'Result<void>': TYPE, 'Ok()': 'const r: Result<void> = Ok()\n    println(r.ok)  //> true', 'Error(PingError.No, "why")': 'const r: Result<void> = Error(PingError.No, "why")\n    println(r.ok)  //> false'}),
    ('const w: Vec<string> = v\n    println(w.length)', {
        'Vec': NAME, 'Vec<string>': 'const w: Vec<string> = Vec.new(ambient, 2)\n    println(w.length)  //> 0', 'Vec<i64>': 'const w: Vec<i64> = v\n    println(w.length)  //> 1'}),
    ('const w: string = x\n    println(w)', {'String.fromFloat(arena, x)': 'const w: string = String.fromFloat(ambient, x)\n    println(w)  //> 1.5'}),
    ('const w: string = n\n    println(w)', {'String.fromInt(arena, n)': 'const w: string = String.fromInt(ambient, n)\n    println(w)  //> 1'}),
    ('const u: u64 = 3\n    const w: string = u\n    println(w)', {
        'f"{n}"': 'const u: u64 = 3\n    const w: string = f"{u}"\n    println(w)  //> 3', 'String.fromInt': NAME, 'i64': NAME}),
    ('const w: i64 = ping(true)?\n    println(w)', {
        'i64': NAME, 'ping(true)?': SAID, 'Result<void>': TYPE, '?': 'ping(true)?\n    const w: i64 = 1\n    println(w)  //> 1', '-> Result<T>': TYPE}),
    ('const w: i64 = Kind\n    println(w)', {
        'i64': NAME, 'Kind': NAME, 'Name { field: value }': 'const w = Spot { n: 2 }\n    println(w.n)  //> 2', 'Name.Member': 'const w: i64 = Kind.B\n    println(w)  //> 1', 'Name.Variant(payload)': 'const w = Shape.Dot(2)\n    println(w.tag == Shape.Dot)  //> true'}),
    # What a pattern is of.
    (arms('&k', 'case Kind.A => println(1)', REST), {'match': NAME, 'match k': arms('k', 'case Kind.A => println(1)', REST) + '  //> 1'}),
    (arms('door', 'case Door.Open => println(1)', REST), {'state': NAME, 'match door.state': arms('door.state', 'case Door.Open => println(1)', REST) + '  //> 2'}),
    (arms('n', 'case foo => println(1)', REST), {'<Type>.<Member>': arms('k', 'case Kind.A => println(1)', REST) + '  //> 1', 'case Status.Ok =>': arms('k', 'case Kind.A => println(1)', REST) + '  //> 1'}),
    (arms('k', 'case Colour.Red => println(1)', REST), {'case Kind.<Member> =>': arms('k', 'case Kind.B => println(1)', REST) + '  //> 2'}),
    # A write where there is no place for it.
    (arms('shape', 'case Shape.Dot(d) => d = 2', REST), {
        'case': NAME, 'if mut': PART, 'while mut': 'mut left = shape\n    while mut Shape.Dot(d) = left\n        d = 2\n        println(d)\n        left = Shape.Empty\n    end  //> 2', 'match': NAME, 'mut': 'if const Shape.Dot(d) = shape\n        mut e = d\n        e = 2\n        println(e)\n    end  //> 2',
        'if mut <Union>.<Variant>(d) = <value>': 'if mut Shape.Dot(d) = shape\n        d = 2\n        println(d)\n    end  //> 2'}),
    ('spot.n = 2', {
        'mut': (('const spot', 'mut spot'), 'spot.n = 2'), 'const': NAME, 'const p: *Node': 'const q: *Spot = &spot\n    println(q.n)  //> 1', 'p.id = 1': (('const spot', 'mut spot'), 'const q: *Spot = &spot\n    q.n = 2\n    println(spot.n)  //> 2'), 'T* const': Only('how C writes it')}),
    ('put(&c)', {
        'mut': (('const c: i64', 'mut c: i64'), 'put(&c)'), 'const': NAME, '@extern': NAME, '@writes(...)': Only('a mark of std/, not advice'), 'v.at(0)': 'const w = v.at(0) ?? 9\n    println(w)  //> 1', 'h.get(k)': 'const h: HashMap<i64, i64> = HashMap.new(ambient, 4)\n    println(h.get(1) ?? 9)  //> 9'}, PUT),
    ('for i in 0 .. 3\n        put(&i)\n    end', {'mut': 'for i in 0 .. 3\n        mut j = i\n        put(&j)\n    end'}, PUT),
    (arms('shape', 'case Shape.Dot(d) => put(&d)', REST), {
        'if mut': 'if mut Shape.Dot(d) = shape\n        put(&d)\n    end', 'while mut': 'mut left = shape\n    while mut Shape.Dot(d) = left\n        put(&d)\n        println(d)\n        left = Shape.Empty\n    end  //> 3', 'mut': 'if const Shape.Dot(d) = shape\n        mut e = d\n        put(&e)\n    end'}, PUT),
    (arms('spots', 'case Plot.At(m) => m.n = 2', REST), {
        'const': NAME, 'if mut': PART, 'while mut': 'mut left = spots\n    while mut Plot.At(m) = left\n        m.n = 2\n        println(m.n)\n        left = Plot.None\n    end  //> 2', 'mut': 'if const Plot.At(m) = spots\n        mut e = m\n        e.n = 2\n        println(e.n)\n    end  //> 2',
        'if mut <Union>.<Variant>(m) = <value>': 'if mut Plot.At(m) = spots\n        m.n = 2\n        println(m.n)\n    end  //> 2'},
     with_fn('union Plot', '    At(Spot)', '    None', 'end').replace('    HERE', '    const spots = Plot.At(spot)\n    HERE')),
    ('println(ping(true) ?? 1)', {
        'ping(true)?': (TO_RESULT, 'ping(true)?'), '-> Result<T>': TYPE,
        'if const Error(e) = ping(true) … end': 'if const Error(e) = ping(true)\n        println(e)\n    end', '_ = ping(true)': '_ = ping(true)'}, IN_NUMBER),
    # A string beside something else.
    ('println(s + n)', {'f"{a}{b}"': 'println(f"{s}{n}")  //> a1'}),
    ('println(true + s)', {'f"{a}{b}"': 'println(f"{true}{s}")  //> truea'}),
    ('println(s + spot)', {'f"{a}{b}"': 'println(f"{s}{spot}")  //> aSpot { n: 1 }'}, DECLS.replace('struct Spot', '@derive(Show)\nstruct Spot')),
    ('println(s < 3)', {
        's.toInt()': '_ = s.toInt()', 'Result<i64>': TYPE, '?': 'println((s.toInt()?) < 3)  //> false', '??': 'println((s.toInt() ?? 9) < 3)  //> false'}, DECLS.replace('s: string = "a"', 's: string = "12"')),
    ('println(x == s)', {
        'f64': NAME, 'String.fromFloat(arena, x)': 'println(s.eq(String.fromFloat(ambient, x)))  //> false', 'a.eq(b)': 'println(s.eq(b))  //> false', 'std/string.blz': Only('a file of the prelude')}),
    ('println(s != true)', {'bool': NAME, 'f"{b}"': 'println(s.eq(f"{true}") == false)  //> true', 'a.eq(b) == false': 'println(s.eq(b) == false)  //> true'}),
    ('println(s == null)', {'a.length == 0': 'println(s.length == 0)  //> false'}),
    ('println(s + v)', {'Vec<i64>': TYPE, '.length': 'println(f"{s}{v.length}")  //> a1', '.capacity': 'println(f"{s}{v.capacity}")  //> a4', 'v[i]': 'println(f"{s}{v[0]}")  //> a1'}),
    ('println(s + get(1))', {'Result': NAME, **some(GET, '?|??|match|Ok(v)|Error(e)')}),
    ('println(null)', {'null': NAME}),
    # An operator that its operands don't have.
    ('println(n and true)', {'n != 0': 'println(n != 0 and true)  //> true'}),
    ('println(v + 1)', {}),
    ('println(-s)', {
        **{o: NAME for o in '+ - * /|+|-|%|==|!=|and|or|not'.split('|')}}),
    ('println(p == n)', {
        **{o: NAME for o in '+ - * /|+|-|%|==|!=|and|or|not'.split('|')}}),
    ('println(*null)', {'null': NAME}),
    ('println(*n)', {'n': 'println(n)  //> 1', '*': NAME}),
    ('println(*p.n)', {'p.n': 'println(p.n)  //> 1', '*': NAME, '.': NAME}),
    ('rd(p)', {'*T': (('q: ptr', 'q: *Spot'), 'rd(p)  //> 1')}, with_fn('fn rd(q: ptr)', '    println((*q).n)', 'end')),
    # An exit with nothing to leave, a return with nothing to give.
    ('each(&v, fn(x) break end)', {'break': NAME, 'return': 'each(&v, fn(x) return end)'}),
    ('g()', {
        '-> i64': (('fn g()', 'fn g() -> i64'), 'println(g())  //> 3'), '-> Result<T>': (('fn g()\n    return 3', 'fn g() -> Result<i64>\n    return Ok(3)'), 'println(g()?)  //> 3'),
        'return': (('return 3', 'return'), 'g()')}, with_fn('fn g()', '    return 3', 'end')),
    ('println(g())', {
        'i64': NAME, 'return': NAME, '-> Result<i64>': (('-> i64\n    return\n', '-> Result<i64>\n    return Error(PingError.No, "why")\n'), 'println(g()?)  //> exit 1: Fatal error propagating to main: why'),
        'return Error(PingError.No, "why")': PART}, with_fn('fn g() -> i64', '    return', 'end')),
    ('println(g()?)', {
        'Result<i64>': TYPE, 'return': NAME, 'return Ok(<value>)': (('    return\n', '    return Ok(3)\n'), 'println(g()?)  //> 3'),
        'return Error(PingError.No, "why")': (('    return\n', '    return Error(PingError.No, "why")\n'), 'println(g()?)  //> exit 1: Fatal error propagating to main: why')},
     with_fn('fn g() -> Result<i64>', '    return', 'end')),
    ('const w: i64 = println(1)\n    println(w)', {'println(...)': Only('what the program wrote'), '@extern': NAME, 'Result<void>': TYPE}),
    ('each(&v, ping2)', {
        'ping2': NAME, 'ping': NAME, 'PingError.No': NAME, 'Result<void>': TYPE,
        'fn(x) match ping2(x) case Ok => return case Error(e) => eprintln(e) end end': 'each(&v, fn(x) match ping2(x) case Ok => return case Error(e) => eprintln(e) end end)',
        'fn(x) _ = ping2(x) end': 'each(&v, fn(x) _ = ping2(x) end)',
        '-> Result<void>': (('f: fn(i64))\n    f(v[0])', 'f: fn(i64) -> Result<void>)\n    f(v[0])?'), 'each(&v, ping2)?  //> exit 1: Fatal error propagating to main: no')},
     with_fn('fn ping2(x: i64)', '    ping(x == 0)?', 'end')),
    ('const w: i32 = s\n    println(w)', {
        'Result<i64>': TYPE, 's.toInt()': PART, '?': PART, '??': 'const w: i32 = checked(s.toInt() ?? 7) ?? 0\n    println(w)  //> 7', 'checked(n)': 'const w: i32 = checked(s.toInt()?)?\n    println(w)  //> exit 1: Fatal error propagating to main: invalid character', 'i32': NAME}),
    (arms('spot', 'case Spot { n: 1 } => println(1)'), {'case _': Only('the start of the arm that the row writes'), 'case _ =>': arms('spot', 'case Spot { n: 1 } => println(1)', REST) + '  //> 1'}),
    # A call that doesn't fit its declaration.
    ('println(s.concat(a, b))', {'a': NAME, '*Arena': TYPE, 'ambient': 'println(s.concat(ambient, b))  //> ab'}),
    ('println(s.concat(ambient))', {'s.concat(arena: *Arena, s2: string)': 'println(s.concat(ambient, b))  //> ab'}),
    ('println(five(3))', {'five()': 'println(five())  //> 5'}),
    # A name that belongs to a type.
    ('const w: Result<i64> = Result.Ok(1)\n    println(w.ok)', {
        'Result.Ok(…)': Only('what the program wrote'), 'Type.Member': NAME, 'Result<T>': TYPE, 'Error(…)': 'const w: Result<i64> = Error(PingError.No, "no")\n    println(w.ok)  //> false', 'case Ok(<binding>) =>': GET['match'], 'case Error(<binding>) =>': GET['match'],
        'Ok(…)': 'const w: Result<i64> = Ok(1)\n    println(w.ok)  //> true'}),
    ('println(Kind_A)', {'Kind_A': NAME, 'Type.Member': NAME, 'Kind.A': 'println(Kind.A)  //> A'}),
    (arms('shape', 'case Shape_Dot(d) => println(d)', REST), {
        'case Shape_Dot': SAID, 'Type.Member': NAME, 'case Shape.Dot': arms('shape', 'case Shape.Dot(d) => println(d)', REST) + '  //> 1'}),
    ('const w: Shape = Shape.Empty()\n    println(w.tag == Shape.Empty)', {
        'Shape.Empty': 'const w: Shape = Shape.Empty\n    println(w.tag == Shape.Empty)  //> true', 'const v = Verdict.Pass': 'const w = Shape.Empty\n    println(w.tag == Shape.Empty)  //> true'}),
    ('const w: Shape = Shape { tag: Shape.Empty }\n    println(w.tag == Shape.Empty)', {
        'Shape { … }': Only('what the program wrote'), 'Shape.<Variant>(<payload>)': 'const w: Shape = Shape.Dot(2)\n    println(w.tag == Shape.Empty)  //> false',
        'Shape.<Variant>': 'const w: Shape = Shape.Empty\n    println(w.tag == Shape.Empty)  //> true'}),
    ('const w: Door = Door { n: 1 }\n    println(w.state)', {
        'Door { … }': Only('what the program wrote'), 'state': NAME, 'Door { state: Door.Closed }': 'const w: Door = Door { state: Door.Closed }\n    println(w.state)  //> Closed'}),
    ('const w: Door = Door { state: Door.Closed, n: 1 }\n    println(w.state)', {
        'state': NAME, 'Door { state: … }': 'const w: Door = Door { state: Door.Closed }\n    println(w.state)  //> Closed'}),
    ('const g = Bag { n: 1 }\n    println(g.put(ambient))', {'g.put(a: *Arena, w: i64)': 'const g = Bag { n: 1 }\n    println(g.put(ambient, 3))  //> 3'},
     with_fn('struct Bag', '    n: i64', 'end', 'fn Bag_put(a: *Arena, b: *Bag, w: i64) -> i64', '    return w', 'end')),
    ('println(1)', {'Lamp.Off': NAME, '<Type>_<name>': Only('how a name is made in C'), 'Type.Name': NAME}, with_fn('machine Lamp', '    state Off', '    state On terminal', '    on Off: Off -> On', 'end')),
    ('const w = Pair { a: 1 }\n    println(w.a)', {
        'Pair<_>': TYPE, 'w.a': NAME, 'Vec.new(a, 4)': 'const w: Vec<i64> = Vec.new(ambient, 4)\n    println(w.length)  //> 0', 'Pair<_> { ... }': 'const w = Pair<i64> { a: 1 }\n    println(w.a)  //> 1'}, with_fn('generic struct Pair<T>', '    a: T', 'end')),
    ('println(use2(fn(x) return x end))', {'f: fn(i64) -> i64': (('f(1, 2)', 'f(1)'), 'println(use2(fn(x) return x end))  //> 1')},
     with_fn('fn use2(f: fn(i64) -> i64) -> i64', '    return f(1, 2)', 'end')),
    ('const z: Spot = Spot { ...n }\n    println(z.n)', {'...': NAME}),
    ('println(v.as())', {
        'v.as(...)': Only('what the program wrote'), 'Vec_as<T, U>': TYPE, 'T': NAME, 'U': NAME, 'Vec<i64>': TYPE, 'Vec_as<i64, U>(&v)': 'println(Vec_as<i64, string>(&v))  //> 1'},
     with_fn('generic fn Vec_as<T, U>(v: *Vec<T>) -> i64', '    return v.length', 'end')),
    # A Result in a slot of another type: its value is taken, or it has none.
    ('save(get(1))?', {'Result<i64>': TYPE, '?': 'save(get(1)?)?', '??': 'save(get(1) ?? 3)?', 'match': NAME, 'Ok(v)': arms('get(1)', 'case Ok(w) => save(w)?', FAILED), 'Error(e)': arms('get(1)', 'case Ok(w) => save(w)?', FAILED)}),
    ('println(uu())', {
        'Result<i64>': TYPE, '?': NAME, '-> Result<T>': (('fn uu() -> i64\n    return get(1)', 'fn uu() -> Result<i64>\n    return Ok(get(1)?)'), 'println(uu()?)  //> 1'),
        '??': (('return get(1)', 'return get(1) ?? 3'), 'println(uu())  //> 1'), 'match': NAME, 'Ok(v)': (('    return get(1)', '    ' + arms('get(1)', 'case Ok(w) => return w', 'case Error(e) => return 0')), 'println(uu())  //> 1'), 'Error(e)': (('    return get(1)', '    ' + arms('get(1)', 'case Ok(w) => return w', 'case Error(e) => return 0')), 'println(uu())  //> 1')},
     with_fn('fn uu() -> i64', '    return get(1)', 'end')),
    ('const z: Spot = Spot { n: get(1) }', {'Result<i64>': TYPE, '?': 'const z: Spot = Spot { n: get(1)? }', '??': 'const z: Spot = Spot { n: get(1) ?? 3 }', 'match': NAME, 'Ok(v)': arms('get(1)', 'case Ok(w) => println(w)', FAILED) + '  //> 1', 'Error(e)': arms('get(1)', 'case Ok(w) =>', '    const z: Spot = Spot { n: w }', '    println(z.n)', FAILED) + '  //> 1'}),
    ('if can(1) println(1) end', {
        'if': NAME, 'elif': NAME, 'Result<bool>': TYPE, '?': 'if can(1)? println(1) end', '??': 'if can(1) ?? false println(1) end', 'match': NAME, 'Ok(v)': arms('can(1)', OK, FAILED) + '  //> false',
        'Error(e)': arms('can(1)', OK, FAILED) + '  //> false', 'r.ok': NAME}, with_fn('fn can(n: i64) -> Result<bool>', '    return Ok(n > 1)', 'end')),
    ('save(quiet(1))?', {'Result<void>': TYPE, '?': 'quiet(1)?\n    save(1)?  //> 1'}, with_fn('fn quiet(n: i64)', '    println(n)', 'end')),
    ('const z: i64 = quiet(1)?\n    println(z)', {
        'i64': NAME, 'quiet(1)?': SAID, 'Result<void>': TYPE, '?': 'quiet(1)?\n    const z: i64 = 1\n    println(z)  //> 1 | 1', '-> Result<T>': TYPE}, with_fn('fn quiet(n: i64)', '    println(n)', 'end')),
    ('main()', {'main': (('fn main()\n', 'fn body()\n    println(1)\nend\nfn main()\n'), 'body()  //> 1')}),
    ('println(Vec_length(&v))', {'recv.length': 'println(v.length)  //> 1'}),
    ('println(String.size(s))', {'recv.length': 'println(s.length)  //> 1'}),
    ('println(Spot.n(p))', {'recv.n': 'println(p.n)  //> 1'}),
    ('Door_Open = Door.Closed', {'Machine.State': NAME, 't.go()': 'mut d = Door { state: Door.Closed }\n    d.open()?\n    println(d.state)  //> Open', 'state': NAME}),
    ('each(&v, mix)', {'mix': NAME, 'fn(x) return mix(...) end': 'each(&v, fn(x) return mix(&v) end)'}, with_fn('fn mix(v: *Vec<i64>)', '    v.push(1)', 'end')),
    ('mut other = Arena.new(64)\n    defer other.destroy()\n    println(other == other)', {
        'Arena': NAME, '&a': 'mut other = Arena.new(64)\n    defer other.destroy()\n    println(&other == &other)  //> true'}),
    ('println(1)', {
        'fn Held_destroy(self: *Held)': (('struct Held\n    n: i64\nend', 'struct Held\n    n: i64\nend\nfn Held_destroy(self: *Held)\nend'), 'println(1)  //> 1')},
     with_fn('@derive(Destroy)', 'struct Held', '    n: i64', 'end')),
    # What a pattern binds.
    (arms('shape', 'case Shape.Dot(d) => println(d)', 'case Shape.Empty() => println(1)'), {
        'case Shape.Circle(r) =>': Only('an example with a union of its own'), 'case Shape.Circle(r) if r > 5 =>': Only('an example with a union of its own'), 'r.w': NAME, 'Shape.Empty(empty)': Only('for one that carries a value, and this one does not'),
        'Shape.Empty': arms('shape', 'case Shape.Dot(d) => println(d)', 'case Shape.Empty => println(1)') + '  //> 1'}),
    (arms('shape', 'case Shape.Dot() => println(1)', REST), {
        'case Shape.Circle(r) =>': arms('shape', 'case Shape.Dot(dot) => println(1)', REST) + '  //> 1', 'case Shape.Circle(r) if r > 5 =>': arms('shape', 'case Shape.Dot(dot) if dot > 5 => println(1)', REST) + '  //> 2', 'r.w': NAME,
        'Shape.Dot(dot)': arms('shape', 'case Shape.Dot(dot) => println(1)', REST) + '  //> 1', 'Shape.Dot': NAME}),
    (arms('ping(true)', 'case Ok() => println(1)', 'case Error(e) => println(e)'), {
        'case Shape.Circle(r) =>': Only('an example with a union of its own'), 'case Shape.Circle(r) if r > 5 =>': Only('an example with a union of its own'), 'r.w': NAME, 'Ok(ok)': Only('for one that carries a value, and this one does not'),
        'Ok': arms('ping(true)', 'case Ok => println(1)', 'case Error(e) => println(e)') + '  //> 1'}),
    (arms('shape', 'case Shape.Dot(d) => println(d)', 'case Shape.Empty(w) => println(1)'), {
        'Shape.Empty': NAME, 'Shape.Empty(w)': SAID, 'case Shape.Empty =>': arms('shape', 'case Shape.Dot(d) => println(d)', 'case Shape.Empty => println(1)') + '  //> 1',
        'if const Shape.Empty = …': 'if const Shape.Empty = shape\n        println(1)\n    end'}),
    (arms('get(1)', OK, FAILED, 'case Error(PingError.No) => println("no")'), {
        'case Error(e) =>': arms('get(1)', OK, 'case Error(PingError.No) => println("no")', FAILED) + '  //> 1'}),
    # A failure that loses its kind.
    ('println(load()?)', {'r.error': NAME, 'Error(…)': Only('what the program wrote'), 'r': (('return Error(r.error)', 'return r'), 'println(load()?)  //> exit 1: Fatal error propagating to main: no')},
     with_fn('fn load() -> Result<i64>', '    const r: Result<i64> = get(0)', '    if r.ok == false return Error(r.error) end', '    return Ok(1)', 'end')),
    ('println(load()?)', {
        'NothingThere': NAME, 'enum PingError': SAID,
        'Error(PingError.NothingThere, "nothing there")': ((('    No\nend', '    No\n    NothingThere\nend'), ('Error("nothing there")', 'Error(PingError.NothingThere, "nothing there")')), 'println(load()?)  //> exit 1: Fatal error propagating to main: nothing there')},
     with_fn('fn load() -> Result<i64>', '    return Error("nothing there")', 'end')),
    # A protocol and what implements it.
    ('println(1)', {
        'say': NAME, 'self: *Self': PART, 'x: i64': SAID, 'Self': NAME, 'implement Speaks for Point': ((('fn say(x: i64)', 'fn say(self: *Self, x: i64)'), ('fn main()', 'struct Point\n    n: i64\nend\nimplement Speaks for Point\n    fn say(self: *Point, x: i64) -> string\n        return "x"\n    end\nend\nfn main()')), 'const at = Point { n: 1 }\n    println(at.say(1))  //> x'), 'Point': NAME,
        'fn say(self: *Self, ...)': (('fn say(x: i64)', 'fn say(self: *Self, x: i64)'), 'println(1)  //> 1')}, with_fn('protocol Speaks', '    fn say(x: i64) -> string', 'end')),
    ('println(1)', {
        'implement Speaks for Spot': SAID, 'say': NAME,
        'fn say(self: *Spot) -> string': (('for Spot\n', 'for Spot\n    fn say(self: *Spot) -> string\n        return "a"\n    end\n'), 'println(1)  //> 1')},
     with_fn('protocol Speaks', '    fn say(self: *Self) -> string', 'end', 'implement Speaks for Spot', 'end')),
    ('println(1)', {
        'implement Speaks for Spot': SAID, 'say': NAME, 'Self': NAME, 'fn say(self: *Spot) -> i64': SAID,
        'fn say(self: *Spot) -> string': (('fn say(self: *Spot) -> i64\n        return 1', 'fn say(self: *Spot) -> string\n        return "a"'), 'println(1)  //> 1')},
     with_fn('protocol Speaks', '    fn say(self: *Self) -> string', 'end', 'implement Speaks for Spot', '    fn say(self: *Spot) -> i64', '        return 1', '    end', 'end')),
    # What can never run.
    ('for i in 0 .. 3\n        break\n        println(i)\n    end', {'break': NAME, 'defer println(i)': 'for i in 0 .. 3\n        defer println(i)\n        break\n    end  //> 0'}),
    ('for i in 0 .. 3\n        mut m = Arena.new(64)\n        println(i)\n        break\n        m.destroy()\n    end', {
        'break': NAME, 'defer m.destroy()': 'for i in 0 .. 3\n        mut m = Arena.new(64)\n        defer m.destroy()\n        println(i)\n        break\n    end  //> 0'}),
    # A generic type without its arguments.
    ('const w: Vec = v\n    println(w.length)', {'Vec<_>': 'const w: Vec<i64> = v\n    println(w.length)  //> 1'}),
    # `?.` is no `?`.
    ('println(ping(true)?.x)', {'?.': NAME, 'Result<void>': TYPE, '<call>?': 'ping(true)?'}),
    ('ping(true)?.foo()', {'?.': NAME, '?': NAME, '.': NAME, 'ping(true)': SAID, 'Result<void>': TYPE, 'ping(true)?': 'ping(true)?'}),
    ('get(1)?.eq(2)', {
        '?.': NAME, '?': NAME, '.': NAME, 'get(1)': SAID, 'Result<i64>': TYPE, 'eq': NAME, 'i64': NAME, 'const v = get(1)?': 'const got = get(1)?\n    println(got)  //> 1'}),
    ('println(spot?.n)', {'?.': NAME, '.': NAME, '<receiver>.n': 'println(spot.n)  //> 1'}),
    ('p?.foo()', {
        '?.': NAME, 'u?.address ?? &fallback': Only('what `?.` is for, and here a method is called'), 'if u != null': 'if p != null println(p.n) end  //> 1', 'u': NAME}),
    (MAP + 'm.get("a")?.push(1)', {
        '?.': NAME, '?': NAME, '.': NAME, 'm.get("a")': SAID, 'Result<Vec<i64>>': TYPE, 'push': NAME, 'm.ref("a")': PART,
        '(m.ref("a")?).push(1)': MAP + '(m.ref("a")?).push(7)\n    println((m.get("a")?).length)  //> 2'}),
    (MAP + '(m.get("a")?).push(1)', {
        'Vec.push': NAME, 'm.get("a")?': SAID, 'b.list.push(x)': (('struct Spot\n', 'struct Bag\n    list: Vec<i64>\nend\nstruct Spot\n'), 'mut b = Bag { list: v }\n    b.list.push(2)\n    println(b.list.length)  //> 2'), 'v': NAME,
        '(m.ref(k)?).push(x)': MAP + '(m.ref("a")?).push(1)\n    println((m.get("a")?).length)  //> 2', 'mut v = m.get("a")?': MAP + 'mut w = m.get("a")?\n    w.push(1)\n    println(w.length)  //> 2'}),
    # A value with no type: what gives it one is the closure parameter's declaration.
    *[('show2(println)', {**dict.fromkeys(names, SAID), 'f': NAME, 'f: fn(i64)': SAID, **({'.foo(...)': Only('the call that the program writes')} if '.foo' in line else {}),
        'f: fn(i64) -> <type>': (('f: fn(i64)', 'f: fn(i64) -> i64'), 'show2(fn(x) return x end)' + prints)},
       with_fn('fn foo_i64(n: i64)', '    println(n)', 'end', 'fn show2(f: fn(i64)) allocs', '    ' + line, 'end'))
      for line, names, prints in (('println(f(1))', ['f(1)'], '  //> 1'), ('const q: i64 = f(1)', ['i64', 'f(1)'], ''), ('println(f(1) + 1)', ['+'], '  //> 2'), ('const q = f(1)', [], ''),
                                  ('f(1).foo()', ['f(1)'], '  //> 1'), ('println(f"{f(1)}")', [], '  //> 1'))],
    *[('show2(println)', {**dict.fromkeys(names, SAID), 'f': NAME, 'f: fn(i64)': SAID, 'f: fn(i64) -> <type>': typed}, with_fn('fn show2(f: fn(i64)) allocs', '    ' + line, 'end'))
      for line, names, typed in (
          ('f(1)[0] = 3', ['f(1)[0]'], (('f: fn(i64)', 'f: fn(i64) -> Vec<i64>'), 'show2(fn(x) return Vec.filled(ambient, 2, x) end)')),
          ('f(1).each(fn(x: i64) println(x) end)', [], Only('it has a type then, and the next text says that the type has no `each`')),
          ('f(1).iter().forEach(fn(x: i64) println(x) end)', [], Only('it has a type then, and the next text says that the type has no `forEach`')))],
    ('println(f"{null}")', {'null': NAME}),
    # A Result whose value is of another type than the slot's.
    ('const q: i64 = word(1)', {
        'i64': NAME, 'string': NAME, 'Result<string>': TYPE, 'Result<i64>': TYPE, 'match': NAME, 'Ok(v)': arms('word(1)', OK, FAILED) + '  //> 7', 'Error(e)': arms('word(1)', OK, FAILED) + '  //> 7',
        '?': 'const t = word(1)?\n    const q: i64 = t.toInt()?\n    println(q)  //> 7', '??': 'const t = word(1) ?? "7"\n    const q: i64 = t.toInt() ?? 0\n    println(q)  //> 7',
        's.toInt()': arms('word(1)', 'case Ok(w) => println(w.toInt() ?? 0)', FAILED) + '  //> 7'}, with_fn('fn word(x: i64) -> Result<string>', '    return Ok("7")', 'end')),
    ('const q: i64 = ambient.reset()', {'i64': NAME, 'ambient.reset()': SAID}),
    ('println(load())', {'return': NAME, 'defer few.clear()': (('    return few.length\n    few.clear()', '    defer few.clear()\n    return few.length'), 'println(load())  //> 0')},
     with_fn('fn load() -> i64 allocs', '    mut few: Vec<i64> = Vec.new(ambient, 2)', '    return few.length', '    few.clear()', 'end')),
    ('println(x.foo())', {'foo_f64': NAME, 'recv.method()': Only('how a call is named'), '<receiver type>_<method>': Only('how a call is named'), '<method>_<type>': Only('how a call is named'), 'import': NAME}),
    (arms('k', 'case Zzz => println(1)', 'case _ => println(2)'), {
        'Kind': NAME, 'Zzz': NAME, 'case Kind.A =>': arms('k', 'case Kind.A => println(1)', 'case _ => println(2)') + '  //> 1', 'case Kind.B =>': arms('k', 'case Kind.B => println(1)', 'case _ => println(2)') + '  //> 2'}),
    ('println(load()?)', {
        'CannotOpen': NAME, 'enum PingError': SAID, 'load': NAME, 'pub': NAME, '-> Result<i64, PingError>': TYPE, 'Error(PingError.CannotOpen, "cannot open")': ((
            ('Error("cannot open")', 'Error(PingError.CannotOpen, "cannot open")'), ('enum PingError\n', 'pub enum PingError\n    CannotOpen\n'), ('load() -> Result<i64>', 'load() -> Result<i64, PingError>')), 'println(load()?)  //> exit 1: Fatal error propagating to main: cannot open')},
     with_fn('pub fn load() -> Result<i64>', '    return Error("cannot open")', 'end')),
    ('println(1)', {'.blz': NAME, 'std/': Only('a folder'), 'std/arena': SAID, 'import "std/math.blz"': (('import "std/arena"\n', 'import "std/math.blz"\n'), 'println(n.max(2))  //> 2'), 'import "helpers.blz"': (('import "std/arena"\n', 'import "near/other.blz"\n'), 'seen(1)  //> 1'), 'Arena': (('import "std/arena"\n', ''), 'println(1)  //> 1')}, 'import "std/arena"\n' + DECLS),
    *[('println(1)', {
        '@extern': NAME, '__blitz_': NAME, '__BLZ_': NAME, '__clo_': NAME, 'pub': NAME, 'Result': NAME, 'ch.send(v)': ((binding + ' performs unsafe\nend\n', 'import "std/concurrency.blz"\n'), 'mut ch: Channel<i64> = Channel.new(ambient, 2)\n    _ = ch.send(3)\n    println(ch.recv(ambient)?)  //> 3'), 'File.openWrite(arena, path)': ((binding + ' performs unsafe\nend\n', 'allow fs path("near/*")\n'), 'mut f = File.openWrite(ambient, "near/written")?\n    f.close()?\n    println(File_exists(ambient, "near/written")?)  //> true'),
        'Arena': NAME, 'arena_alloc': NAME, 'string': NAME, 'String_from': NAME, 'BLZ_LEN': NAME}, binding + ' performs unsafe\nend\n' + DECLS)
      for binding in ('@extern(header: "<stdio.h>", symbol: "__blitz_arena_reset")\nfn channel_send(n: i64) -> i64', '@extern(header: "near/own.h")\nfn own_go(n: i64) -> i64')],
    ('println(s.toInt() ?? "a")', {'??': 'println(s.toInt() ?? 7)  //> 7'}),
    # A number between Blitz and C: the binding takes C's type, and the call converts.
    *[(use.replace('@', f'bound({arg})'), {**dict.fromkeys(C_TYPES, NAME), c if c in C_TYPES else '_Bool': ((f'bound(n: {said}', f'bound(n: {right}'), use.replace('@', f'bound({form})') + f'  //> {prints}')},
       f'@extern(header: "near/num.h", symbol: "own_{c.strip("_").lower()}")\nfn bound(n: {said}) -> {gives} performs unsafe\nend\n' + DECLS)
      for use, c, said, right, gives, arg, form, prints in (
          ('const at = -7.9\n    println(@)', 'int', 'f64', 'i32', 'i32', 'at', 'checked(toInt_f64(at)?)?', '-7'), ('println(@)', 'int', 'i64', 'i32', 'i32', 'n', 'checked(n)?', '1'),
          ('println(@)', 'unsigned', 'i32', 'u32', 'u32', '5', '5', '5'), ('println(@)', 'long', 'u64', 'i64', 'i64', '5', '-5', '-5'), ('println(@)', 'ssize_t', 'u64', 'i64', 'i64', '5', '-5', '-5'),
          ('println(@)', 'size_t', 'i64', 'u64', 'u64', 'n', 'checked(n)?', '1'), ('println(@)', 'float', 'f64', 'f32', 'f32', '1.5', '1.5', '1.5'), ('println(@)', 'double', 'i64', 'f64', 'f64', 'n', 'n.toFloat()', '1'),
          ('println(@)', '_Bool', 'i32', 'bool', 'bool', '3', 'n < 2', 'true'), ('println(@)', '_Bool', 'f64', 'bool', 'bool', '3.5', 'n < 2', 'true'),
          ('println(@)', 'level', 'f64', 'u32', 'u32', '1.0', '1', '1'), ('println(@)', 'side', 'u32', 'i32', 'i32', '1', '-1', '-1'))],
    ('const got = Command.new(ambient, "/usr/bin/cat")\n    println(got.program)', {
        'allow': NAME, 'command -v': Only('a command of the shell'), 'allow proc exec("/usr/bin/cat")': (('allow stdio\n', 'allow stdio\nallow proc exec("/usr/bin/cat")\n'), 'const got = Command.new(ambient, "/usr/bin/cat")\n    println(got.program)  //> /usr/bin/cat')},
     PROCESS + 'allow stdio\nallow proc exec("/usr/bin/ls")\n' + DECLS),
    ('const q: i8 = get(1)', {
        'Result<i64>': TYPE, 'i64': NAME, 'i8': NAME, 'match': NAME, 'Ok(v)': 'match get(1)\n        case Ok(v) => show_small(checked(v) ?? 0)\n        case Error(e) => println(e)\n    end  //> 1', 'Error(e)': PART,
        '?': 'const q: i8 = checked(get(1)?)?', '??': 'const q: i8 = checked(get(1) ?? 0) ?? 0', 'checked(n)': 'const q: i8 = checked(get(1)?)?'},
     with_fn('fn show_small(x: i8)', '    println(x)', 'end')),
    # A text with no kind, in a program that has no enum for it yet, and in one that has two.
    ('load()?', {
        'end': NAME, 'CannotOpen': NAME, 'enum PError': PART, 'Error(PError.CannotOpen, "cannot open")': (P_ERROR[:2], 'load()?  //> exit 1: Fatal error propagating to main: cannot open')},
     bare('fn load() -> Result<void>', '    return Error("cannot open")', 'end')),
    ('load(1)?', {
        'end': NAME, 'CannotOpen': NAME, 'CannotRead': NAME, 'enum PError': PART, 'Error(PError.CannotOpen, "cannot open")': (P_ERROR, 'load(1)?  //> exit 1: Fatal error propagating to main: cannot read'), 'Error(PError.CannotRead, "cannot read")': (P_ERROR, 'load(1)?  //> exit 1: Fatal error propagating to main: cannot read')},
     bare('fn load(n: i64) -> Result<void>', '    if n > 5 return Error("cannot open") end', '    if n > 3 return Error("cannot open") end', '    return Error("cannot read")', 'end')),
    ('load("a", 1)?', {
        'end': NAME, 'CannotOpen': NAME, 'enum PError': PART, 'Error(PError.CannotOpen, "cannot open")': PART, 'Error(PError.<what failed>, t)': ((*P_ERROR[:2], ('Error(t)', 'Error(PError.CannotRead, t)')), 'load("a", 1)?  //> exit 1: Fatal error propagating to main: a')},
     bare('fn load(t: string, n: i64) -> Result<void>', '    if n > 5 return Error("cannot open") end', '    return Error(t)', 'end')),
    ('println(load(1)?)', {
        **dict.fromkeys(('CannotOpen', 'Large', 'load', 'pub'), NAME), '-> Result<i64, Small | Large>': TYPE, 'enum Small': PART,
        'Error(Small.CannotOpen, "cannot open")': ((
            ('Error("cannot open")', 'Error(Small.CannotOpen, "cannot open")'), ('enum Small', 'pub enum Small\n    CannotOpen'), ('enum Large', 'pub enum Large'), ('-> Result<i64>', '-> Result<i64, Small | Large>')), 'println(load(1)?)  //> exit 1: Fatal error propagating to main: cannot open')},
     bare('enum Small', '    A', 'end', 'enum Large', '    B', 'end', 'pub fn load(n: i64) -> Result<i64>', '    if n > 5 return Error(Small.A, "a") end', '    if n > 4 return Error(Large.B, "b") end', '    return Error("cannot open")', 'end')),
    # (The same two enums with each Error's kind said. The one above says nothing of the signature on its own line: until its last Error has a kind, nobody knows the set.)
    ('println(load(1)?)', {
        **dict.fromkeys(('Large', 'Small', 'Small.A', 'load', 'pub'), NAME), 'pub enum Small': PART, 'pub enum Large': PART, BROKEN: Only('a second way, and a row of its own follows it'),
        '-> Result<i64, Large.B | Small.A>': ((('enum Small', 'pub enum Small'), ('enum Large', 'pub enum Large'), ('-> Result<i64>', '-> Result<i64, Large.B | Small.A>')), 'println(load(1)?)  //> 1')},
     bare('enum Small', '    A', 'end', 'enum Large', '    B', 'end', 'pub fn load(n: i64) -> Result<i64>', '    if n > 5 return Error(Small.A, "a") end', '    if n > 4 return Error(Large.B, "b") end', '    return Ok(n)', 'end')),
    # What another module has and this one can't call.
    ('hidden(1)', {'blz doc': Only('a command'), 'pub': 'seen(1)  //> 1'}, 'import "near/other.blz"\n' + DECLS),
    ('println(made().n)', {'pub': NAME, 'fn Gone_destroy(self: *Gone)': Only('what the module wrote'), 'pub fn Gone_destroy(self: *Gone)': (('far/tidy.blz', 'far/tidied.blz'), 'println(made().n)  //> 1')},
     'import "far/tidy.blz"\n' + DECLS),
    # A type of the module has the name that an import's function has, and a generic function that of one that the type has.
    ('println(made_up())', {'Doc': NAME, 'Doc.alloc': NAME, 'Doc_alloc': (('far/doc.blz', 'far/page.blz'), 'println(made_up())  //> 4')}, 'import "far/doc.blz"\n' + DECLS),
    *[('const a = Doc { n: 3 }\n    println(a.hash())', {'Doc_hash': follows},
       with_fn('@derive(Hash)', 'struct Doc', '    n: i64', 'end', 'generic fn Doc_hash<T>(x: T) -> T', '    return x', 'end')) for follows in (
        (('generic fn Doc_hash', 'generic fn same'), 'const a = Doc { n: 3 }\n    const b = Doc { n: 3 }\n    println(a.hash() == b.hash())  //> true'),
        'const a = Doc { n: 3 }\n    println(Doc_hash<Doc>(a).n)  //> 3')],
    (NUMBERED, {'case _ =>': (('    end\nend\nfn main', '        case _ => return 9999\n    end\nend\nfn main'), NUMBERED + '  //> 8')}, PIGEONS),
    # What needs an arena, or a value that a thread can carry.
    *[('helper(1)?', {
        **dict.fromkeys(names, NAME), '*Arena': TYPE, 'test': NAME, 'main': NAME, 'ambient': NAME,
        'allocs': ((head, head + ' allocs'), 'helper(1)?' + prints), **extra},
       with_fn(head, *body, 'end'))
      for head, body, names, extra, prints in (
          ('fn helper(a: i64)', ['    assertEq(a, 1)?'], ['assertEq'], {'assert(a == b)': (('assertEq(a, 1)', 'assert(a == 1)'), 'helper(1)?')}, ''),
          ('fn helper(a: i64) -> Result<void>', ['    assertEq(a, 1)?', '    return Ok()'], ['assertEq'], {'assert(a == b)': (('assertEq(a, 1)', 'assert(a == 1)'), 'helper(1)?')}, ''),
          ('fn helper(a: i64)', ['    if a > 9 return Error(PingError.No, f"{a}") end'], [], {}, ''),
          ('fn helper(a: i64)', ['    println(f"{a}")'], [], {}, '  //> 1'))],
    ('println(helper(1))', {
        '*Arena': TYPE, '&arena': (OWN, 'println(helper(1))  //> 1'), 'mut arena = Arena.new(64 * 1024)': (OWN, 'println(helper(1))  //> 1'), 'defer arena.destroy()': (OWN, 'println(helper(1))  //> 1')},
     with_fn('fn helper(a: i64) -> i64', '    return f"{a}".length', 'end')),
    ('spawn(ambient) work(2, fn(y) return y * 2 end)', {
        'wk<f64>(...)': ((('fn work(x: i64, body: fn(i64) -> i64)', 'generic fn work<T>(x: T)'), ('println(body(x))', 'println(1)')), 'spawn(ambient) work<f64>(2.0)  //> 1')}, with_fn('fn work(x: i64, body: fn(i64) -> i64)', '    println(body(x))', 'end')),
    ('println((null ?? 3) + 1)', {'null': NAME, '??': NAME, 'a?.b': ((('struct Spot\n    n: i64\n', 'struct Spot\n    n: i64\n    next: *Spot\n'), ('Spot { n: 1 }', 'Spot { n: 1, next: null }')), 'println((p?.next?.n ?? 3) + 1)  //> 4')}),
    ('const q = null', {'null': NAME, 'const p: *<type> = null': 'const q: *Spot = null'}),
    ('const q = ping(true)?', {'?': NAME, 'const x: i64 = ...': 'const q: i64 = 3\n    println(q)  //> 3', 'f(x)?': 'ping(true)?'}),
    # The kind of a failure: asked for, and given.
    ('const r = get(1)\n    println(r.error == PingError.No)', {
        'case Error(PingError.No) =>': arms('get(1)', OK, 'case Error(PingError.No) => println("no")', FAILED) + '  //> 1', 'case Error(e) =>': arms('get(0)', OK, 'case Error(PingError.No) => println("no")', FAILED) + '  //> no',
        'if const Error(PingError.No) = r': 'const r = get(1)\n    if const Error(PingError.No) = r println("no") end'}),
    ('println(kinds(1)?)', {
        'kinds': NAME, 'PingError': NAME, 'Error(<the kind>, "no")': (('Error("no")', 'Error(PingError.No, "no")'), 'println(kinds(1)?)  //> 1')},
     with_fn('fn kinds(n: i64) -> Result<i64, PingError>', '    if n > 1 return Error("no") end', '    return Ok(n)', 'end')),
    ('println(kinds(1)?)', {
        'kinds': NAME, 'pub': NAME, 'Mine.Bad': NAME, 'Mine': NAME, 'pub enum Mine': PART,
        '-> Result<i64, Mine.Bad>': (('enum Mine\n    Bad\nend\npub fn kinds(n: i64) -> Result<i64>', 'pub enum Mine\n    Bad\nend\npub fn kinds(n: i64) -> Result<i64, Mine.Bad>'), 'println(kinds(1)?)  //> 1'),
        'case Error(e) => return Error(LoadError.Broken, e)': ((('fn kinds(n: i64) -> Result<i64>', 'fn kinds(n: i64) -> Result<i64, LoadError.Broken>'), ('    if n > 1 return Error(Mine.Bad, "x") end\n    return Ok(n)', '    ' + arms('bad(n)', 'case Ok(w) => return Ok(w)', BROKEN)), ('pub fn kinds', 'fn bad(n: i64) -> Result<i64>\n    if n > 1 return Error(Mine.Bad, "x") end\n    return Ok(n)\nend\npub fn kinds'), LOAD_ERROR), 'println(kinds(1)?)  //> 1')},
     with_fn('enum Mine', '    Bad', 'end', 'pub fn kinds(n: i64) -> Result<i64>', '    if n > 1 return Error(Mine.Bad, "x") end', '    return Ok(n)', 'end')),
    ('mut rs: Vec<Res> = Vec.new(ambient, 2)\n    const two: Vec<Res> = rs.clone(ambient)\n    println(two.length)', {
        'Vec_clone<Res>': TYPE, 'Res': NAME, 'Res_clone': NAME, 'clone': NAME,
        'x.clone(arena)': 'mut rs: Vec<Res> = Vec.new(ambient, 2)\n    rs.push(Res { n: 5 })\n    mut two: Vec<Res> = Vec.new(ambient, 2)\n    for i in 0 .. rs.length  two.push(rs[i].clone(ambient)) end\n    println(two[0].n)  //> 5'},
     with_fn('@derive(Destroy)', 'struct Res', '    n: i64', 'end', 'fn Res_destroy(self: *Res)', '    println(self.n)', 'end',
             'fn Res_clone(self: *Res, a: *Arena) -> Res', '    return Res { n: self.n }', 'end')),
    # A constructor where a function goes, and what a `return` leaves behind it.
    ('g2(Ok)?', {'fn(...) -> R': TYPE, 'Ok': NAME, 'fn(x) return Ok(x) end': 'g2(fn(x) return Ok(x) end)?  //> 1'}, with_fn('fn g2(f: fn(i64) -> Result<i64>)', '    println(f(1)?)', 'end')),
    ('g2(Error)', {'fn(...) -> R': TYPE, 'Error': NAME, 'fn(x) return Error(PingError.No, x) end': 'g2(fn(x) return Error(PingError.No, x) end)  //> false'},
     with_fn('fn g2(f: fn(string) -> Result<i64>)', '    println(f("a").ok)', 'end')),
    ('println(stop3(1)?)', {'return': NAME, 'defer save(n)?': (('    return Ok(n)\n    save(n)?', '    defer save(n)?\n    return Ok(n)'), 'println(stop3(1)?)  //> 1')},
     with_fn('fn stop3(n: i64) -> Result<i64>', '    return Ok(n)', '    save(n)?', 'end')),
    # Where the receiver goes, beside the arena.
    ('println(s.repeat(3))', {'repeat': NAME, 's.repeat(ambient, 3)': 'println(s.repeat(ambient, 3))  //> aaa', 'String_repeat(arena: *Arena, s: string, n: i64)': 'println(String.repeat(ambient, s, 3))  //> aaa'}),
    ('println(p.cat(3))', {'cat': NAME, 'p.cat(3, ambient)': 'println(p.cat(3, ambient))  //> a', 'Spot_cat(s: *Spot, w: i64, a: *Arena)': 'println(Spot_cat(p, 3, ambient))  //> a'},
     with_fn('fn Spot_cat(s: *Spot, w: i64, a: *Arena) -> string', '    return "a".clone(a)', 'end')),
    ('println(String.tri(s))', {'String': NAME, 'String.trim(arena: *Arena, s: string)': 'println(String.trim(ambient, s))  //> a'}),
    ('mut m: HashMap<Shape, i64> = HashMap.new(ambient, 4)\n    m.insert(Shape.Empty, 3)', {
        'HashMap<Shape, i64>': TYPE, 'char': NAME, 'bool': NAME, 'HashMap<i64, Order>': 'mut m: HashMap<i64, Shape> = HashMap.new(ambient, 4)\n    m.insert(3, Shape.Empty)\n    println(m.length)  //> 1'}),
    # A name that is near another.
    ('main2()', {'import': NAME}),
    ('five2()', {'import': NAME}),
    # An arena that isn't there.
    ('println(text(1))', {
        'allocs': (('-> string', '-> string allocs'), 'println(text(1))  //> 1'), 'ambient': NAME, '*Arena': TYPE, 'test': NAME, 'main': NAME},
     with_fn('fn text(n: i64) -> string', '    return f"{n}"', 'end')),
    ('println(made(1))', {
        'ambient': NAME, 'allocs': (('-> string', '-> string allocs'), 'println(made(1))  //> ab'), 'with arena': Only('what a function without `allocs` has'), '*Arena': TYPE, 'test': NAME, 'main': NAME},
     with_fn('fn made(n: i64) -> string', '    return "a".concat(ambient, "b")', 'end')),
    ('println(made(1))', {
        'allocs': (('fn made(n: i64) -> string', 'fn made(n: i64) -> string allocs'), 'println(made(1))  //> 1'), 'ambient': NAME, '*Arena': TYPE, 'test': NAME, 'main': NAME},
     with_fn('fn mk(n: i64) -> string allocs', '    return f"{n}"', 'end', 'fn made(n: i64) -> string', '    return mk(n)', 'end')),
    ('println(v.iter().collect(3).length)', {'collect': NAME, 'v.iter().map(f).collect()': 'println(v.iter().map(fn(y) return y + 1 end).collect().length)  //> 1'}),
    # A type that has no size or no name.
    ('println(1)', {'next: *Node': (('next: Node', 'next: *Node'), 'println(1)  //> 1'), 'Vec<Node>': (('next: Node', 'next: Vec<Node>'), 'println(1)  //> 1')},
     with_fn('struct Node', '    id: i64', '    next: Node', 'end')),
    ('const t: *Tree<i64> = null\n    println(t == null)', {
        '*Tree<T>': (('*Tree<Vec<T>>', '*Tree<T>'), 'const t: *Tree<i64> = null\n    println(t == null)  //> true'), '*Tree<Tree<T>>': TYPE},
     with_fn('generic struct Tree<T>', '    v: T', '    sub: *Tree<Vec<T>>', 'end')),
    ('println(1)', {'Type.Member': NAME, 'Point': (('struct point', 'struct Point'), 'println(1)  //> 1'), 'HttpRequest': NAME}, with_fn('struct point', '    n: i64', 'end')),
    # An arm that isn't one.
    (arms('n', 'case _ => println(1)', 'case 2 => println(2)'), {'case _': arms('n', 'case 2 => println(2)', 'case _ => println(1)') + '  //> 1'}),
    (arms('get(1)', 'case Good(w) => println(w)', 'case _ => println(1)'), {
        '_': NAME, 'case Ok(<binding>) =>': arms('get(1)', OK, 'case _ => println(1)') + '  //> 1', 'case Error(<binding>) =>': arms('get(1)', OK, FAILED) + '  //> 1'}),
    ('return 3', {'return': NAME, 'main': NAME, 'fn main() -> i64': (('fn main()\n', 'fn main() -> i64\n    if five() > 9 return 1 end\n'), 'return 3  //> exit 3: ')}),
    ('spawn(ambient) fn()\n        break\n    end', {'break': NAME, 'Channel': NAME, 'return': 'spawn(ambient) fn()\n        return\n    end'}),
    ('c(2)', {'name: fn(...) -> R': (('fn main()', 'fn call(name: fn(i64) -> i64) -> i64\n    return name(2)\nend\nfn main()'), 'println(call(fn(w) return w + 1 end))  //> 3')}),
    ('return Ok()', {
        'main': NAME, 'int main(...)': Only('what C has'), 'fn main() -> i64': (('fn main() -> Result<void>', 'fn main() -> i64'), 'return 0'), 'return': NAME,
        'fn main()': (('fn main() -> Result<void>', 'fn main()'), 'ping(true)?'), '?': NAME}, DECLS.replace('fn main()', 'fn main() -> Result<void>')),
    ('println(p == &n)', {'==': NAME, '!=': NAME}),
    # A field that is called, and a function that the dot doesn't find.
    ('println(s.length())', {'length': NAME, 's.length': 'println(s.length)  //> 1'}),
    ('println(v.capacity())', {'capacity': NAME, 'v.capacity': 'println(v.capacity)  //> 4'}),
    ('println(p.n(3))', {'n': NAME, 'p.n': 'println(p.n)  //> 1'}),
    ('v.wipe()', {
        'Vec_i64_wipe': NAME, 'Vec_wipe': NAME, 'Vec_wipe(...)': 'Vec_wipe(&v)  //> 1', 'generic fn': (('fn Vec_wipe(v: *Vec<i64>)', 'generic fn Vec_wipe<T>(v: *Vec<T>)'), 'v.wipe()  //> 1')},
     with_fn('fn Vec_wipe(v: *Vec<i64>)', '    println(v.length)', 'end')),
    ('hide(&v, 1)', {'more': (('more: i64)', 'some: i64)'), 'hide(&v, 1)  //> 1')},
     with_fn('fn more(x: i64) -> i64', '    return x + 1', 'end', 'fn hide(v: *Vec<i64>, more: i64) allocs', '    println(v.map(more).length)', 'end')),
    # What a file imports, and what it may touch.
    ('rd("data/a")', {'x': NAME, 'pub': NAME, '@path(x)': (('pub fn rd', '@path(x)\npub fn rd'), 'rd("data/a")  //> false')}, 'allow stdio\nallow fs path("data/*")\n' + with_fn('pub fn rd(x: string) allocs', '    const t = File.read(ambient, x)', '    println(t.ok)', 'end')),
    ('println(n.max(2))', {
        'n.max(...)': Only('what the program wrote'), 'test': NAME, 'import "std/math.blz"': (IMPORT_MATH, 'println(n.max(2))  //> 2')}),
    ('println(File.exists(ambient, "/etc/passwd") ?? false)', {
        'allow fs path("/etc/passwd")': (('allow fs', 'allow fs path("/etc/passwd")\nallow fs'), 'println(File.exists(ambient, "/etc/passwd") ?? false)  //> true'), 'allow': NAME},
     'allow stdio\nallow fs path("data/*")\n' + DECLS),
    (SAVED, {'path(...)': Only('the grant in general'), '.': NAME, '..': NAME, 'allow fs path("out/*")': (allowing('allow fs path("out/*")'), SAVED)}),
    (SAVED_STAR, {'path(...)': Only('the grant in general'), '.': NAME, '..': NAME, 'allow fs path("./*")': (allowing('allow fs path("./*")'), SAVED_STAR)}),
    (SAVED.replace('out/a', 'a\\0b'), {'path(...)': Only('the grant in general')}),
    # The first `allow` line of a file limits all that the file does, so the one advised names the rest of it.
    (SAVED_X, {'path(...)': Only('the grant in general'), 'allow env, fs path("**")': (allowing('allow env, fs path("**")'), SAVED_X),
               'path("<directory>/**")': (allowing('allow env, fs path("out/**")'), SAVED_X)}, OS + DECLS),
    (SAVED_X, {'path(...)': Only('the grant in general'), 'allow fs path("**")': (allowing('allow fs path("**")'), SAVED_X),
               'path("<directory>/**")': (allowing('allow fs path("out/**")'), SAVED_X)}, OS + 'allow env, fs\n' + DECLS),
    (STARTED, {'exec(...)': Only('the grant in general'), 'command -v': Only('a command of the shell'), 'allow proc exec("/usr/bin/ls")': (allowing('allow proc exec("/usr/bin/ls")'), STARTED + '  //> true')}, PROCESS + DECLS),
    (STARTED_X, {'exec(...)': Only('the grant in general'), 'command -v <program>': Only('a command of the shell'), 'allow env, proc exec("/usr/bin/<program>")': (allowing('allow env, proc exec("/usr/bin/locale")'), STARTED_X + '  //> true'),
                 'exec("/usr/lib/gcc/**")': (allowing('allow env, proc exec("/usr/bin/**")'), STARTED_X + '  //> true')}, OS + PROCESS + DECLS),
    ('println(1)', {'x': NAME}, PROCESS + with_fn(
        'fn both(x: string) -> Result<void> allocs', '    println(File.read(ambient, x)?)', '    mut run = Command.new(ambient, x)', '    println(run.program)', '    return Ok()', 'end')),
    (SAVED.replace('out/a', 'a\\0b'), {'path(...)': Only('the grant in general')}, 'allow fs path("out/*")\n' + DECLS),
    ('println(1)', {'test': NAME}, 'import "std/vec.blz"\n' + DECLS),
    ('println(x.sqrt())', {'.blz': NAME, 'import "std/math.blz"': (('import std.math\n', 'import "std/math.blz"\n'), 'println(x.sqrt())  //> 1.22474')}, 'import std.math\n' + DECLS),
    ('println(x.sqrt())', {'.blz': NAME, 'import "std/math.blz"': (('"std/math"', '"std/math.blz"'), 'println(x.sqrt())  //> 1.22474')}, 'import "std/math"\n' + DECLS),
    ('const d: Deque<i64> = Deque.new(ambient, 2)\n    println(d.length)', {
        '.blz': NAME, 'Deque': NAME, 'import "std/deque.blz"': (('import Deque\n', 'import "std/deque.blz"\n'), 'const d: Deque<i64> = Deque.new(ambient, 2)\n    println(d.length)  //> 0')},
     'import Deque\n' + DECLS),
    ('println(n)', {'.blz': NAME, 'import "std/math.blz"': (('import Mutex\n', 'import "std/math.blz"\n'), 'println(n.max(2))  //> 2'), 'Mutex': NAME}, 'import Mutex\n' + DECLS),
    ('println(n)', {'.blz': NAME, 'int': NAME, 'i64': (('import int\n', ''), 'println(n)  //> 1')}, 'import int\n' + DECLS),
    ('println(n)', {'.blz': NAME, 'Vec': (('import Vec\n', ''), 'println(v.length)  //> 1')}, 'import Vec\n' + DECLS),
    ('println(n)', {'std/vector.blz': SAID, 'vector': NAME, 'Vec': (('import "std/vector.blz"\n', ''), 'println(v.length)  //> 1')}, 'import "std/vector.blz"\n' + DECLS),
    ('println(1)', {
        'f': NAME, 'pub': NAME, '@release(f)': (('pub fn shut', '@release(f)\npub fn shut'), 'println(1)  //> 1')},
     with_fn('pub fn shut(f: File) -> Result<void, FsError>', '    f.close()?', 'end')),
    ('println(1)', {'pub': (('struct Hidden', 'pub struct Hidden'), 'println(1)  //> 1')}, with_fn('struct Hidden', '    n: i64', 'end', 'pub fn show(h: Hidden) -> i64', '    return h.n', 'end')),
    ('const got = Command.new(ambient, "rm")\n    println(got.program)', {
        'command -v': Only('a command of the shell'), 'c.arg(…)': 'mut got = Command.new(ambient, "/usr/bin/ls")\n    got.arg("-l")\n    println(got.program)  //> /usr/bin/ls', 'Command.find(arena, name)': (('allow stdio', 'allow stdio, env, fs'), 'println(Command.find(ambient, "ls").ok)  //> true'),
        'allow proc exec("…")': (('allow stdio', 'allow stdio, fs\nallow proc exec("/usr/bin/rm")'), 'const got = Command.new(ambient, "/usr/bin/rm")\n    println(got.program)  //> /usr/bin/rm')},
     'import "std/process.blz"\nallow stdio\nallow proc exec("/usr/bin/ls")\n' + DECLS),
    # A name that is misspelled.
    ('println(PingEror.No == PingError.No)', {'PingError': 'println(PingError.No == PingError.No)  //> true'}),
    ('const w = Shap.Dot(1)\n    println(w.tag == Shape.Empty)', {'import': NAME}),
    # A failure whose kind is asked for, or handed on.
    ('println(load()?)', {
        'r.error': NAME, 'return': NAME, 'if const Error(e) = r return Error(e) end': (('if r.ok == false return Error(r.error) end', 'if const Error(e) = r return Error(e) end'), 'println(load()?)  //> exit 1: Fatal error propagating to main: no')},
     with_fn('fn load() -> Result<string>', '    const r: Result<i64> = get(0)', '    if r.ok == false return Error(r.error) end', '    return Ok("a")', 'end')),
    ('println(load()?)', {
        'get(0).error': SAID, 'match get(0)': (('    return Error(get(0).error)', '    match get(0)\n        case Ok(v) => return Ok("a")\n        case Error(e) => return Error(e)\n    end'), 'println(load()?)  //> exit 1: Fatal error propagating to main: no'),
        'case Ok(v) => <what a good one gives>': Only('the arm that the row writes'), 'case Error(e) => return Error(e)': PART, 'end': NAME},
     with_fn('fn load() -> Result<string>', '    return Error(get(0).error)', 'end')),
    ('println(load("a")?)', {
        'enum PingError': SAID, 'Error(PingError.<what failed>, t)': (('Error(t)', 'Error(PingError.No, t)'), 'println(load("a")?)  //> exit 1: Fatal error propagating to main: a')},
     with_fn('fn load(t: string) -> Result<i64>', '    return Error(t)', 'end')),
    ('println(load()?)', {
        'load': NAME, 'pub': NAME, 'get': NAME, 'PingError.No': NAME, 'PingError': NAME, 'case Error(e) => return Error(LoadError.Broken, e)': ((('pub fn load() -> Result<i64>\n    return get(0)', 'pub fn load() -> Result<i64, LoadError.Broken>\n    ' + arms('get(0)', 'case Ok(w) => return Ok(w)', BROKEN)), LOAD_ERROR), 'println(load() ?? 7)  //> 7'),
        'pub enum PingError': ((('enum PingError', 'pub enum PingError'), ('pub fn load() -> Result<i64>', 'pub fn load() -> Result<i64, PingError.No>')), 'println(load()?)  //> exit 1: Fatal error propagating to main: no'),
        '-> Result<i64, PingError.No>': TYPE}, with_fn('pub fn load() -> Result<i64>', '    return get(0)', 'end')),
    ('println(load()?)', {
        'load': NAME, 'pub': NAME, 'get': NAME, 'PingError.No': NAME, '-> Result<i64, PingError.No>': (('load() -> Result<i64>', 'load() -> Result<i64, PingError.No>'), 'println(load()?)  //> exit 1: Fatal error propagating to main: no')},
     with_fn('pub fn load() -> Result<i64>', '    return get(0)', 'end').replace('enum PingError', 'pub enum PingError')),
    (arms('load()', OK, 'case Error(Two.A) => println("a")'), {
        'PingError.No': NAME, 'get': NAME, 'case Error(PingError.No) =>': arms('load()', OK, 'case Error(Two.A) => println("a")', 'case Error(PingError.No) => println("b")') + '  //> b',
        'case Error(e) =>': arms('load()', OK, 'case Error(Two.A) => println("a")', FAILED) + '  //> no'}, TWO_KINDS),
    ('if const Error(Two.A) = load()\n        println("a")\n    end', {
        'if const': SAID, 'PingError.No': NAME, 'get': NAME, 'Ok': NAME, 'else': 'if const Error(Two.A) = load()\n        println("a")\n    else\n        println("b")\n    end  //> b',
        'if const Error(e) = load()': 'if const Error(e) = load()\n        println(e)\n    end  //> no', 'case Ok =>': PART, 'case Error(Two.A) =>': PART, 'case Error(e) =>': PART,
        'match load()': arms('load()', 'case Ok => println(1)', 'case Error(Two.A) => println("a")', FAILED) + '  //> no'}, TWO_KINDS),
    # One that a field holds: nothing says its kinds, and where its type is each instance's own the hint says how it is read.
    (HELD, {'load': NAME, 'pub': NAME, '-> Result<i64, LoadError.Broken>': TYPE, BROKEN: ((('    return h.r', '    match h.r\n        case Ok(w) => return Ok(w)\n        ' + BROKEN + '\n    end'), LOAD_ERROR, *NAMED[0]), HELD + '  //> 1')},
     holding('pub fn load(h: *Kept) -> Result<i64>', '    return h.r')),
    (HELD, {'load': NAME, 'pub': NAME, '-> Result<i64, LoadError.Broken>': TYPE, 'h.r': NAME, 'match r': PART, 'const r: Result<i64> = h.r': PART,
            BROKEN: ((('    return h.r', '    const r: Result<i64> = h.r\n    match r\n        case Ok(w) => return Ok(w)\n        ' + BROKEN + '\n    end'), LOAD_ERROR, *NAMED[1]), HELD + '  //> 1')},
     holding('pub generic fn load<T>(h: *T) -> Result<i64>', '    return h.r')),
    (HELD + '\n    mut words = Words { r: Ok("a") }\n    println(load(&words)?)', {
        'load': NAME, 'pub': NAME, '-> Result<i64, LoadError.Broken>': TYPE, 'h.r': NAME, 'const r = h.r': PART, 'r.value': NAME,
        'if r.ok == false return Error(LoadError.Broken, r.error) end': ((
            ('    println(h.r?)', '    const r = h.r\n    if r.ok == false return Error(LoadError.Broken, r.error) end\n    println(r.value)'), LOAD_ERROR, *NAMED[1]), HELD + '\n    mut words = Words { r: Ok("a") }\n    println(load(&words)?)' + '  //> 1 | 1 | a | 1')},
     holding('pub generic fn load<T>(h: *T) -> Result<i64>', '    println(h.r?)', '    return Ok(1)')),
    # An address, a constant, a statement of nothing.
    ('println((&five()) == null)', {'const v = f(...)': 'const w = five()\n    println(&w == null)  //> false', '&v': 'const w = five()\n    println(&w == null)  //> false'}),
    ('println((&(n + 1)) == null)', {
        '&(n + 1)': SAID, '+': NAME, 'const v = n + 1': 'const w = n + 1\n    println(&w == null)  //> false', '&v': 'const w = n + 1\n    println(&w == null)  //> false', '&': NAME}),
    ('c = 2', {'mut': (('const c: i64', 'mut c: i64'), 'c = 2'), 'const': NAME}),
    ('for i in 0 .. 3\n        i = 2\n    end', {
        'for mut i': Only('what the parser refuses'), 'mut': 'mut last: i64 = 0\n    for i in 0 .. 3\n        last = i\n    end\n    println(last)  //> 2'}),
    ('n == 3', {'==': NAME, '=': 'n = 3'}),
    ('n', {'x = ...': 'n = 2', 'const x = ...': 'const w = n\n    println(w)  //> 1', '=': 'n = 2'}),
    ('break', {'break': NAME, 'return': 'return'}),
    ('println(five)', {'fn(...) -> R': TYPE, 'five(...)': 'println(five())  //> 5'}),
    ('println(_)', {'_': NAME, 'case _ =>': arms('n', 'case 1 => println(1)', REST) + '  //> 1', '_ = f()': '_ = ping(true)'}),
    # A `match` that leaves something out, or names what isn't there.
    (arms('k', 'case Kind.A => println(1)'), {'case _ =>': arms('k', 'case Kind.A => println(1)', REST) + '  //> 1'}),
    (arms('n', 'case 1 => println(1)'), {'case _': Only('the start of the arm that the row writes'), 'case _ =>': arms('n', 'case 1 => println(1)', 'case _ =>') + '  //> 1', 'null': NAME}),
    (arms('p', 'case null => println(1)'), {
        'case _': Only('the start of the arm that the row writes'), 'if': NAME, 'if p == null … end': 'if p == null println(1) end', 'case _ =>': arms('p', 'case null => println(1)', 'case _ =>')}),
    (arms('at_first<i64>(&v)', 'case null => println(1)'), {
        'case _': Only('the start of the arm that the row writes'), 'if': NAME, 'if at_first<i64>(&v) == null … end': 'if at_first<i64>(&v) == null println(1) end',
        'case _ =>': arms('at_first<i64>(&v)', 'case null => println(1)', 'case _ =>')}, AT_FIRST),
    (arms('may_have(1) ?? null', 'case null => println(1)'), {
        'case _': Only('the start of the arm that the row writes'), 'if': NAME, 'if (may_have(1) ?? null) == null … end': 'if (may_have(1) ?? null) == null println(1) end  //> 1',
        'case _ =>': arms('may_have(1) ?? null', 'case null => println(1)', 'case _ =>') + '  //> 1'}, AT_FIRST),
    ('const w = keep<string>(s) ?? 3', {
        'keep<string>(s)?': 'keep<string>(s)?', 'if const Error(e) = keep<string>(s) … end': 'if const Error(e) = keep<string>(s) println(e) end',
        '_ = keep<string>(s)': '_ = keep<string>(s)'}, AT_FIRST),
    (arms('get(1)', OK), {
        'PingError.No': NAME, 'case Error(PingError.No) =>': arms('get(1)', OK, 'case Error(PingError.No) => println(1)') + '  //> 1',
        'case Error(e) =>': GET['match']}),
    # (A closure that gives nothing has no `return Error(e)`, whatever the function around it gives.)
    (EACH.replace('HERE', arms('get(w)', OK)), {
        'PingError.No': NAME, 'case Error(PingError.No) =>': EACH.replace('HERE', arms('get(w)', OK, 'case Error(PingError.No) => println(1)')) + '  //> 1',
        'case Error(e) =>': EACH.replace('HERE', arms('get(w)', OK, 'case Error(e) => println(e)')) + '  //> 1'}, IN_RESULT),
    (arms('get(1)', OK), {
        'PingError.No': NAME, 'case Error(PingError.No) =>': arms('get(1)', OK, 'case Error(PingError.No) => println(1)') + '  //> 1',
        'case Error(e) =>': GET['match'], 'return Error(e)': arms('get(1)', OK, 'case Error(e) => return Error(e)') + '  //> 1'}, IN_RESULT),
    (arms('get(1)', OK, 'case Err(e) => println(e)', FAILED), {
        '_': NAME, 'Error': NAME, 'Err': NAME, 'case Error(<binding>) =>': GET['match']}),
    (arms('get(1)', 'case Some(w) => println(w)', OK, FAILED), {'_': NAME, 'Result': NAME, 'Some': NAME, 'case Ok(<binding>) =>': GET['match']}),
    (arms('get(1)', OK, 'case None => println(1)', FAILED), {'_': NAME, 'Result': NAME, 'None': NAME, 'case Error(<binding>) =>': GET['match']}),
    (arms('shape', 'case Dot(d) => println(d)', REST), {
        '<Type>.<Member>': Only('the arm that the row writes'), 'case Shape.Dot(<binding>) =>': arms('shape', 'case Shape.Dot(d) => println(d)', REST) + '  //> 1'}),
    # What goes by another name here.
    ('mut d = Door.new()\n    d.open()', {
        'state': NAME, 'mut t = Door { state: Door.<FirstState> }': 'mut d = Door { state: Door.Closed }\n    d.open()?'}),
    # A state that a machine's own text names: the statement is right, and the declaration is mended.
    ('println(1)', {
        'Door_Closed': NAME, 'door.Closed': (('door.Door_Closed', 'door.Closed'), 'println(1)  //> 1'),
        'door.Open': (('door.Door_Closed', 'door.Open'), 'println(1)  //> 1')}, PAIR.replace('door.Closed', 'door.Door_Closed')),
    ('println(1)', {'door.Closed': (('door.Clsed', 'door.Closed'), 'println(1)  //> 1')}, PAIR.replace('door.Closed', 'door.Clsed')),
    ('println(v.len())', {'s.length': 'println(s.length)  //> 1', 'v.length': 'println(v.length)  //> 1'}),
    ('println(v.get(0))', {'v[i]': 'println(v[0])  //> 1', 'v.at(i)': 'println(v.at(0) ?? 1)  //> 1', 'Result': NAME, '.get(i)': Only('the name of elsewhere, which it refuses')}),
    ('const w = Spot(1)\n    println(w.n)', {'Spot { field: value }': 'const w = Spot { n: 1 }\n    println(w.n)  //> 1'}),
    ('println(v.map(fn(w: i64) println(w) end).length)', {
        'U': NAME, 'return': 'println(v.map(fn(w: i64) return w end).length)  //> 1', 'fn(x) -> i64': 'println(v.map(fn(w: i64) -> i64 return w end).length)  //> 1',
        'for i in 0 .. v.length': 'for i in 0 .. v.length\n        println(v[i])\n    end  //> 1'}),
    ('println(v.iter().map(fn(w: i64) println(w) end).collect().length)', {
        'collect()': SAID, 'map': NAME, '.length': NAME, 'const x: T = ...': 'const all: Vec<i64> = v.iter().map(fn(w: i64) return w end).collect()\n    println(all.length)  //> 1', '.for_each(f)': 'v.iter().for_each(fn(w: i64) println(w + 1) end)  //> 2',
        '.map(f).collect()': Only('what the program wrote'), 'return': 'println(v.iter().map(fn(w: i64) return w end).collect().length)  //> 1'}),
    ('const i: i64 = x\n    println(i)', {
        'const x: i64 = 1.5': Only('what it refuses, and what C made of it'), 'const x: u8 = 300.9': Only('what it refuses, and what C made of it'), 'toInt_f64(x)': 'println(toInt_f64(x)?)  //> 1', 'Result<i64>': TYPE,
        '?': 'println(toInt_f64(x)?)  //> 1', '??': 'println(toInt_f64(x) ?? 0)  //> 1'}),
    ('const i: i64 = s\n    println(i)', {
        's.toInt()': 'println(s.toInt()?)  //> exit 1: Fatal error propagating to main: invalid character', 'Result<i64>': TYPE, '?': 'println(s.toInt()?)  //> exit 1: Fatal error propagating to main: invalid character', '??': 'println(s.toInt() ?? 0)  //> 0'}),
    # Where a body finds an arena: a closure, a function that a `spawn` runs, a task, a function that stands in for a generated one, one
    # that is handed over by its name, and a method of an `implement`.
    ('println(quiet(2))', own(('hand(n, fn(x: i64) println(f"{x}") end)', 'hand(n, fn(x: i64)\n        ' + CREATED + 'println(f"{x}".concat(&arena, "!"))\n    end)'), 'println(quiet(2))  //> 2! | 2'),
     with_fn(*HAND, 'fn quiet(n: i64) -> i64', '    hand(n, fn(x: i64) println(f"{x}") end)', '    return n', 'end')),
    ('spawn(ambient) work(3)', {'?': Only('what must not be written there'), **own(('    println(f"{n}")', '    ' + CREATED + 'println(f"{n}".concat(&arena, "!"))'), 'spawn(ambient) work(3)  //> 3!')},
     with_fn('fn work(n: i64)', '    println(f"{n}")', 'end')),
    ('spawn(ambient) fn()\n        println(f"{five()}")\n    end', {'?': Only('what must not be written there'), 'ambient': NAME, '*Arena': TYPE, 'end': NAME,
        'with arena(64 * 1024) as w': 'spawn(ambient) fn()\n        with arena(64 * 1024) as w\n            println(f"{five()}".concat(ambient, "!"))\n        end\n    end  //> 5!'}),
    (SAME, own(('    println(f"{a.n}")', '    ' + CREATED + 'println(f"{a.n}".concat(&arena, "!"))'), SAME + '  //> 4! | true'),
     with_fn(*HELD_TWO, 'fn Pack_equal(a: *Pack, b: *Pack) -> bool', '    println(f"{a.n}")', '    return a.n == b.n', 'end')),
    (SAME, {'ambient': NAME, 'allocs': NAME, 'with arena': PART, 'with arena(64 * 1024) as a': (('    println("a".concat(ambient, "b"))', '    with arena(64 * 1024) as w\n        println("a".concat(ambient, "b"))\n    end'), SAME + '  //> ab | true'), 'end': NAME},
     with_fn(*HELD_TWO, 'fn Pack_equal(a: *Pack, b: *Pack) -> bool', '    println("a".concat(ambient, "b"))', '    return a.n == b.n', 'end')),
    (SAME, {'ambient': NAME, '*Arena': TYPE, 'end': NAME, 'with arena(64 * 1024) as w': (('    show(a.n, ' + SHOWN + ')', '    with arena(64 * 1024) as w\n        show(a.n, ' + SHOWN + ')\n    end'), SAME + '  //> 4 | true')},
     with_fn(*HAND, *HELD_TWO, 'fn Pack_equal(a: *Pack, b: *Pack) -> bool', '    show(a.n, ' + SHOWN + ')', '    return a.n == b.n', 'end')),
    ('println(quiet(2))', {**SUPPLIED, 'allocs': (('quiet(n: i64) -> i64', 'quiet(n: i64) -> i64 allocs'), 'println(quiet(2))  //> 2 | 2')},
     with_fn(*HAND, 'fn quiet(n: i64) -> i64', '    show(n, ' + SHOWN + ')', '    return n', 'end')),
    ('show(2, told)', {**SUPPLIED, 'allocs': (('told(n: i64) -> string', 'told(n: i64) -> string allocs'), 'show(2, told)  //> 2')},
     with_fn(*HAND, 'fn told(n: i64) -> string', '    return f"{n}"', 'end')),
    ('println(spot.say())', {**SUPPLIED, 'allocs': (('self: *Spot) -> string', 'self: *Spot) -> string allocs'), 'println(spot.say())  //> 1')}, with_fn(*SPEAKER)),
    ('println(quiet(2))', {'allocs': NAME, 'end': NAME, 'with arena(64 * 1024) as a': (('    println(mk(n))', '    with arena(64 * 1024) as a\n        println(mk(n))\n    end'), 'println(quiet(2))  //> 2 | 2')},
     with_fn('fn mk(n: i64) -> string allocs', '    return f"{n}"', 'end', 'fn quiet(n: i64) -> i64', '    println(mk(n))', '    return n', 'end')),
    ('spawn(ambient) work(3)', {'?': Only('what must not be written there'), 'ambient': NAME, 'allocs': NAME, 'with arena': PART, 'end': NAME,
        'with arena(64 * 1024) as a': (('    println("a".concat(ambient, "b"))', '    with arena(64 * 1024) as a\n        println("a".concat(ambient, "b"))\n    end'), 'spawn(ambient) work(3)  //> ab')},
     with_fn('fn work(n: i64)', '    println("a".concat(ambient, "b"))', 'end')),
    ('spawn(ambient) work(3)', {'end': NAME, 'arena.destroy()': SAID, 'if const Error(e) = <call>': (('    assertEq(n, 4)?', '    if const Error(e) = assertEq(n, 4) println("not 4") end'), 'spawn(ambient) work(3)  //> not 4')},
     with_fn('fn work(n: i64)', '    mut arena = Arena.new(64 * 1024)', '    defer arena.destroy()', '    assertEq(n, 4)?', 'end')),
    # Where a `?` can stand: not in a closure, whose type is the parameter's, nor in what a `defer` runs, nor in a function whose signature
    # is another's.
    ('v.sort(fn(a, b) return get(a) end)', {**no_result('get(1)', '  //> 1'), 'Result<i64>': TYPE, '??': 'v.sort(fn(a, b) return (get(b) ?? 0) - (get(a) ?? 0) end)\n    println(v[0])  //> 2'}, DECLS.replace('v.push(1)', 'v.push(1)\n    v.push(2)')),
    ('println(v.filter(can).length)', {**no_result('can(1)', '  //> true'), 'Result<bool>': TYPE, 'can': NAME, 'r.ok': NAME, '??': 'println(v.filter(fn(a) return can(a) ?? false end).length)  //> 1'}, with_fn('fn can(n: i64) -> Result<bool>', '    return Ok(n > 0)', 'end')),
    ('defer println(get(1))', {**no_result('get(1)', '  //> 1'), '??': 'defer println(get(1) ?? 3)  //> 1'}),
    (SAME, {**no_result('get(b.n)', '  //> true', 'return w == a.n', 'return a.n == get(b.n)', SAME), 'Result': NAME, '??': (('== get(b.n)', '== (get(b.n) ?? 0)'), SAME + '  //> true')}, with_fn(*HELD_TWO, 'fn Pack_equal(a: *Pack, b: *Pack) -> bool', '    return a.n == get(b.n)', 'end')),
    ('println(v.map(took)[0])', {**no_result('get(n)', '  //> 1', 'return w', 'return get(n)', 'println(v.map(took)[0])'), 'Result<i64>': TYPE, '??': (('return get(n)', 'return get(n) ?? 3'), 'println(v.map(took)[0])  //> 1')}, with_fn('fn took(n: i64) -> i64', '    return get(n)', 'end')),
    ('hand(1, fn(x: i64) give(x)?.up() end)', {'?.': NAME, '?': NAME, '.': NAME, 'Result<Spot>': TYPE, 'give(x)': SAID, 'v.up()': PART, 'else': NAME, 'end': NAME,
        'if mut Ok(v) = give(x)': 'hand(1, fn(x: i64)\n        if mut Ok(v) = give(x)\n            v.up()\n        else\n            println("bad")\n        end\n    end)  //> 2'}, with_fn(*HAND, *GIVE)),
    (MAP + 'hand(1, fn(x: i64) m.get("a")?.push(x) end)', {'?.': NAME, '?': NAME, '.': NAME, 'Result<Vec<i64>>': TYPE, 'm.get("a")': SAID, 'case Ok(v) =>': PART, 'v.push(x)': PART, 'match': NAME,
        'match m.ref("a")': MAP + 'hand(1, fn(x: i64)\n        match m.ref("a")\n            case Ok(v) => v.push(x)\n            case Error(e) => println("bad")\n        end\n    end)\n    println((m.get("a")?).length)  //> 2'}, with_fn(*HAND)),
    ('hand(1, fn(x: i64) if get(x) and true println(x) end end)', {'Result': NAME, '.ok': NAME, '??': 'hand(1, fn(x: i64) println(get(x) ?? 3) end)  //> 1', 'not r.ok': 'hand(1, fn(x: i64)\n        const r = get(x)\n        if not r.ok println("bad") else println("good") end\n    end)  //> good',
        **dict.fromkeys(('const r = <call>', 'r.ok'), 'hand(1, fn(x: i64)\n        const r = get(x)\n        if r.ok println(x) end\n    end)  //> 1')}, with_fn(*HAND)),
    ('give(1)?.up()', {'?.': NAME, '?': NAME, '.': NAME, 'Result<Spot>': TYPE, 'give(1)': SAID, 'v.up()': PART, 'mut v = give(1)?': 'if true\n        mut v = give(1)?\n        v.up()\n    end  //> 2'}, with_fn(*GIVE)),
    ('spot?.up()', {'?.': NAME, '.': NAME, 'Spot': NAME, 'spot': NAME, 'spot.up()': 'spot.up()  //> 2'}, with_fn(*GIVE).replace('const spot:', 'mut spot:')),
    ('v.sort(fn(a, b) return a + get(b) end)', {'Result': NAME, **no_result('get(1)', '  //> 1'), '??': 'v.sort(fn(a, b) return a - (get(b) ?? 0) end)\n    println(v[0])  //> 1'}, DECLS.replace('v.push(1)', 'v.push(2)\n    v.push(1)')),
    (SAME, {**no_result('text.toInt()', '  //> true', 'return w == a.n', 'const m: i64 = text\n    return a.n == m', SAME), 'Result<i64>': TYPE, 's.toInt()': (('= text\n', '= text.toInt() ?? 0\n'), SAME + '  //> true'), '??': (('= text\n', '= text.toInt() ?? 0\n'), SAME + '  //> true')}, with_fn(*HELD_TWO, 'fn Pack_equal(a: *Pack, b: *Pack) -> bool', '    const text: string = "4"', '    const m: i64 = text', '    return a.n == m', 'end')),
    ('hand(1, fn(x: i64)\n        return x\n    end)', {'return': 'hand(1, fn(x: i64)\n        println(x)\n        return\n    end)  //> 1'}, with_fn(*HAND)),
    # A string beside what is no string, and what has no text.
    ('println(ps)', {'raw(p[0])': 'println(raw(ps[0]))  //> a'}, DECLS.replace('HERE', 'const ps: *string = &s\n    HERE')),
    ('println(f"{ps}")', {'raw(p[0])': 'println(f"{raw(ps[0])}")  //> a'}, DECLS.replace('HERE', 'const ps: *string = &s\n    HERE')),
    ('println(s + ps)', {'*string': TYPE, 'raw(p[0])': 'println(s.concat(ambient, raw(ps[0])))  //> aa'}, DECLS.replace('HERE', 'const ps: *string = &s\n    HERE')),
    ('println(s[0] == "a")', {'u8': NAME, 'b == "x"[0]': 'println(s[0] == "a"[0])  //> true'}),
    ('println(s[0] != "a")', {'u8': NAME, 'b != "x"[0]': 'println(s[0] != "a"[0])  //> false'}),
    ('println(s != null)', {'a.length > 0': 'println(s.length > 0)  //> true'}),
    ('println(get(0).value())', {'value': NAME, **some(GET, '?|??|match|Ok(v)|Error(e)')}),
    ('println(parsed)', {'@derive': NAME, 'JSON.getString': 'println(JSON.getString(parsed))  //> ab', 'JSON.stringify': 'println(JSON.stringify(ambient, parsed))  //> "ab"'}, 'import "std/json.blz"\n' + DECLS.replace('HERE', 'const parsed = JSON.parse(ambient, "\\"ab\\"")?\n    HERE')),
    ('println(file)', {'File': NAME}, 'allow fs path("near/*")\n' + DECLS.replace('HERE', 'mut file = File.openWrite(ambient, "near/one")?\n    defer file.close()?\n    HERE')),
    ('println(file.fd())', {
        **dict.fromkeys('File File_fd close createExclusive createOwnerOnly exists import isDir isFile link openAppend openWrite read remove rename size stat write writeStr'.split(), NAME),
        **dict.fromkeys(('recv.method()', '<receiver type>_<method>', '<method>_<type>'), Only('how a call is named'))}, 'allow fs path("near/*")\n' + DECLS.replace('HERE', 'mut file = File.openWrite(ambient, "near/one")?\n    defer file.close()?\n    HERE')),
    # A machine is in a state that its literal names, and its events move it.
    ('const room = Room { n: 1 }\n    println(room.n)', {
        'Room': NAME, 'door: Door': Only('the field that is left out, with its type'),
        'door: Door { state: Door.Closed }': 'const room = Room { n: 1, door: Door { state: Door.Closed } }\n    println(room.door.state)  //> Closed'}, ROOM),
    ('const hall = Hall { n: 1 }\n    println(hall.n)', {
        'Hall': NAME, 'room.door: Door': Only('the field that is left out, with its type'), 'room': 'const hall = Hall { n: 1, room: Room { n: 1, door: Door { state: Door.Open } } }\n    println(hall.room.door.state)  //> Open',
        'Room': NAME}, with_fn(*ROOMS, 'struct Hall', '    n: i64', '    room: Room', 'end')),
    ('println(q?.door.state == Door.Open)', {
        'q?.door.state': SAID, 'q': NAME, 'Door.state': Only('the type of a state'), 'if q != null': 'if q != null println(q.door.state == Door.Open) end  //> false',
        'q.door.state': PART, '(q?.door ?? …).state': 'println((q?.door ?? Door { state: Door.Open }).state)  //> Closed'}, ROOM),
    ('const got = q?.door\n    println(got.state)', {
        'q?.door': SAID, 'q': NAME, 'Door': NAME, 'if q != null': 'if q != null println(q.door.state) end  //> Closed', 'q.door': PART,
        'q?.door ?? …': 'const got = q?.door ?? Door { state: Door.Open }\n    println(got.state)  //> Closed'}, ROOM),
    ('mut d = Door { state: n }\n    println(d.state)', {
        'n': NAME, 'Door { state: Door.<State> }': 'mut d = Door { state: Door.Open }\n    println(d.state)  //> Open'}),
    ('mut d = Door { state: Door.Closed }\n    d.state = Door.Open', {
        'd.state': SAID, 'state': NAME, 'blz verify': Only('the command that judges the edges'), 'Door': 'mut d = Door { state: Door.Closed }\n    d.open()?\n    println(d.state)  //> Open',
        'Door { state: Door.Closed }': 'mut d = Door { state: Door.Open }\n    d = Door { state: Door.Closed }\n    println(d.state)  //> Closed'}),
    ('mut lamp = Lamp { state: Lamp.Off }\n    lamp.state = Lamp.Low', {
        'lamp.state': SAID, 'state': NAME, 'blz verify': Only('the command that judges the edges'), 'Lamp': 'mut lamp = Lamp { state: Lamp.Off }\n    lamp.dim()?\n    println(lamp.state)  //> Low',
        'Lamp { state: Lamp.Off }': 'mut lamp = Lamp { state: Lamp.Low }\n    lamp = Lamp { state: Lamp.Off }\n    println(lamp.state)  //> Off'},
     with_fn('machine Lamp', '    state Off', '    state Low', '    state Broken terminal', '    on dim: Off -> Low', '    on fall: Off | Low -> Broken', 'end')),
    ('mut d = Door { state: Door.Closed }\n    const at = &d.state', {
        '&d.state': SAID, 'state': NAME, 'blz verify': Only('the command that judges the edges'), 'Door': 'mut d = Door { state: Door.Closed }\n    d.open()?\n    println(d.state)  //> Open',
        'Door { state: Door.Closed }': 'mut d = Door { state: Door.Open }\n    d = Door { state: Door.Closed }\n    println(d.state)  //> Closed'}),
    ('println(make(ambient).n)', {
        'alloc Room {...}': Only('what the program writes, without its fields'), 'allocs': ((MAKES, 'fn make() -> *Room allocs'), 'println(make().n)  //> 1'), 'with arena': Only('the other place that has one'), 'arena': NAME,
        'Room.alloc': Only('the form that this literal stands for, and why not that one')}, with_fn(*ROOMS, MAKES, '    return alloc Room { n: 1, door: Door { state: Door.Closed } }', 'end')),
    # A second handle over the fields of the first.
    ('const h = make(1)\n    const held = Handle { ...h, fd: 2 }\n    held.close()', {
        'h': NAME, 'fd': NAME, '...h': 'const h = make(1)\n    const held = Handle { tries: h.tries, fd: 2 }\n    held.close()\n    h.close()  //> 2 | 1'}, HANDLE),
    ('const held = Handle { ...make(1), fd: 2 }\n    held.close()', {
        'fd': NAME, '...': 'const h = make(1)\n    const held = Handle { tries: h.tries, fd: 2 }\n    held.close()\n    h.close()  //> 2 | 1'}, HANDLE),
    # A cleanup belongs to the type.
    ('mut arena = Arena.new(4096)\n    defer arena.destroy()\n    arena.track(p)', {
        'track': SAID, '@derive(Destroy)': PART, 'fn Node_destroy(self: *Node)': PART, 'Node.allocTracked(&arena)': (
            ('fn main()', '@derive(Destroy)\nstruct Node\n    n: i64\nend\nfn Node_destroy(self: *Node)\n    println(self.n)\nend\nfn main()'),
            'mut arena = Arena.new(4096)\n    const node = Node.allocTracked(&arena)\n    node.n = 7\n    arena.destroy()  //> 7')}),
]

if refusal('println(1)'):
    sys.exit('FAIL: the program without a wrong statement is refused:\n' + refusal('println(1)')[:400])
failed, read, followed = 0, [], {}


def mark(text):
    return hashlib.sha256(text.encode()).hexdigest()[:6]


def fail(text):
    global failed
    failed += 1
    print('FAIL: ' + text)


def bare_name(text):
    return re.fullmatch(r'@?\.?\w+(\.\w+)*|<\w+>|[^\w\s<>]{1,3}|[<>=!]=|<<|>>|[<>]|\+ - \* /', text)


def a_type(text):
    return re.fullmatch(r'(-> )?\*?[A-Z]\w*<.*>|\*\w+|fn\(.*\)( -> .*)?', text)


def in_one_line(text):
    return ' '.join(text.split())


# {the program: {the statement in it: (the row, what it prints)}}
for statement, forms, *around in ROWS:
    decls = around[0] if around else DECLS
    said = refusal(statement, decls)
    shown = statement.split('\n')[0]
    if not said:
        fail(f'`{shown}` is accepted')
        continue
    read.append(said)
    quoted = set(re.findall(r'`([^`\n]+)`', said))
    for q in sorted(quoted - set(forms)):
        fail(f'the text for `{shown}` has `{q}`, and its row does not say how to follow it:\n    {said[:900]}')
    for q in sorted(set(forms) - quoted):
        fail(f'the text for `{shown}` no longer has `{q}`:\n    {said[:900]}')
    written = [decls.replace('HERE', statement)]
    for q in sorted(quoted & set(forms)):
        if isinstance(forms[q], Only):
            continue
        changes, form = forms[q] if isinstance(forms[q], tuple) else ((), forms[q])
        form, _, prints = form.partition('  //> ')
        program = decls
        for old, new in [changes] if changes and isinstance(changes[0], str) else changes:
            if old not in program:
                fail(f'the row of `{shown}` changes a text that its program does not have: {old}')
            program = program.replace(old, new)
        written.append(program.replace('HERE', form))
        told, before = followed.setdefault(program, {}).setdefault(form, (f'`{shown}` is told `{q}`', prints))
        if before != prints:
            fail(f'`{form}` prints {before!r} where {told}, and {prints!r} in the row of `{shown}`')
    the_program, the_forms = in_one_line(written[0]), in_one_line(' '.join(written[1:]))
    for q in sorted(quoted & set(forms)):
        why = forms[q]
        if why is NAME and not bare_name(q) or why is TYPE and not a_type(q) or why is SAID and in_one_line(q) not in the_program or why is PART and in_one_line(q) not in the_forms:
            fail(f'the row of `{shown}` takes `{q}` for {why}, and it is none: write the form that follows it')
        elif isinstance(why, Only) and re.search(r'(?i)\b(write|declare|add|pass|call|use|mark|import) (it )?`' + re.escape(q) + '`', said) and in_one_line(q) not in the_forms:
            fail(f'the text for `{shown}` orders `{q}`, and no form of its row writes it')


CC = ['gcc', '-O0', '-fwrapv', '-w', '-Iheader', '-I' + REPO + '/lib']
os.makedirs('header', exist_ok=True)
subprocess.run([*CC, '-x', 'c-header', REPO + '/lib/preamble.h', '-o', 'header/preamble.h.gch'], check=True)


def outputs(decls, forms):
    """What each of @forms prints, in one program that runs the one of them whose number it is given."""
    asks = [f'if picked() == {k}\n    println("#")\n    {form}\n    end' for k, form in enumerate(forms)]
    refused = refusal('\n    '.join(asks) + '\n    println("#")', decls + 'fn picked() -> i64\n    return 7007007\nend\n')
    if refused:
        return refused
    code = open('p.c').read()
    if code.count('7007007') != 1:
        return 'nothing calls the function that the form is in, so it never runs'
    open('p.c', 'w').write(code.replace('7007007', 'atoll(getenv("FORM"))'))
    p = subprocess.run([*CC, 'p.c', '-o', 'p.x', '-lm', '-lpthread'], capture_output=True, text=True)
    if p.returncode:
        return 'the C compiler: ' + p.stderr
    out = []
    for k, form in enumerate(forms):
        p = subprocess.run(['./p.x'], capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL, env={**os.environ, 'FORM': str(k), 'X': 'out/x', 'RUN': '/usr/bin/locale'})
        prints = p.stdout.split('#\n', 1)[-1]
        # (What a task prints is there when the program ends.)
        prints = prints.replace('#\n', '') if 'spawn(' in form else prints.split('#\n')[0]
        out.append(' | '.join(prints.split('\n')[:-1] + ([f'exit {p.returncode}: {p.stderr.strip()}'] if p.returncode else [])))
    return out


# The forms of one program are compiled together, and one by one only where that is refused.
for decls, forms in followed.items():
    got = outputs(decls, forms)
    if isinstance(got, str):
        alone = [outputs(decls, [form]) for form in forms]
        for form, one in zip(forms, alone):
            if isinstance(one, str):
                fail(f'{forms[form][0]}, and `{form}` is refused:\n    {one[:600]}')
        if not any(isinstance(one, str) for one in alone):
            fail(f'{len(forms)} forms compile one by one and not together, so one disturbs another: give it a program of its own (the third part of a row)')
        got = [one if isinstance(one, str) else one[0] for one in alone]
    for (form, (told, prints)), one in zip(forms.items(), got):
        if one != prints:
            fail(f'{told}, and `{form}` prints {one!r}: its row says {prints!r}. If that is what the text promised, write it behind the form, `  //> {one}`')

# EVERY BODY. What an expression is told of a `?`, a `??` or an arena rests on the body around it (src/body_at.blz), so each kind
# of body is asked, and each form offered there is written there and compiles.
AROUND = """enum No
    A
end
struct S
    n: i64
end
fn get(n: i64) -> Result<i64>
    if n < 0 return Error(No.A, "no") end
    return Ok(n)
end
fn mk(n: i64) -> string allocs
    return f"{n}"
end
fn hand(n: i64, f: fn(i64))
    f(n)
end
fn use_up(n: i64)
    println(n)
end
fn hand_value(n: i64, f: fn(i64) -> i64)
    println(f(n))
end
fn hand_result(n: i64, f: fn(i64) -> Result<i64>)
    println(f(n).ok)
end
"""


def body(head, tail='', use='println(a(1))'):
    """A function `a` that has the asked statement, and a `main` that uses it."""
    return f'{head}\n    HERE\n{tail}end\nfn main()\n    {use}\nend\n'


BACK = '    return n\n'
STEP = '@derive(Equal)\nstruct Out\n    s: S\nend\nfn S_equal(a: *S, b: *S) -> bool\n    HERE\n    return a.n == b.n\nend\nfn main()\n    const o = Out { s: S { n: 1 } }\n    println(Out_equal(&o, &o))\nend\n'
BODIES = {
    '`main`': 'fn main()\n    HERE\nend\n', '`main` with an exit code': 'fn main() -> i64\n    HERE\n    return 0\nend\n', 'a `test`': 'test "a"\n    HERE\nend\n',
    'a function with no return type': body('fn a(n: i64)', use='a(1)?'), 'a function that returns a number': body('fn a(n: i64) -> i64', BACK),
    'a function that returns a Result': body('fn a(n: i64) -> Result<i64>', '    return Ok(n)\n', 'println(a(1)?)'), 'a function that returns a text': body('fn a(n: i64) -> string', '    return "a"\n'),
    'a function handed over by its name': body('fn a(n: i64)', use='hand(1, a)'), 'a function handed over above it': 'fn main()\n    hand(1, a)\nend\nfn a(n: i64)\n    HERE\nend\n',
    'a generic': body('generic fn a<T>(t: T) -> i64', '    return 1\n', 'println(a<i64>(1) + a<bool>(true))'), 'a generic with no return type': body('generic fn a<T>(t: T)', use='a<i64>(1)?'),
    'a method': body('fn S_go(self: *S) -> i64', '    return self.n\n', 'const s = S { n: 1 }\n    println(s.go())'),
    'an `implement`': 'protocol Goes\n    fn go(self: *Self) -> i64\nend\nimplement Goes for S\n    fn go(self: *S) -> i64\n        HERE\n        return self.n\n    end\nend\nfn main()\n    const s = S { n: 1 }\n    println(s.go())\nend\n',
    'a closure': 'fn main()\n    hand(1, fn(x: i64)\n        HERE\n    end)\nend\n', 'a closure that returns a number': 'fn main()\n    hand_value(1, fn(x: i64) -> i64\n        HERE\n        return x\n    end)\nend\n',
    'a closure that returns a Result': 'fn main()\n    hand_result(1, fn(x: i64) -> Result<i64>\n        HERE\n        return Ok(x)\n    end)\nend\n',
    'a closure with no arena around it': body('fn a(n: i64) -> i64\n    hand(1, fn(x: i64)', '    end)\n' + BACK), 'a closure in a closure': body('fn a(n: i64) -> i64\n    hand(1, fn(x: i64)\n    hand(2, fn(y: i64)', '    end)\n    end)\n' + BACK),
    'a task': 'fn main()\n    spawn(ambient) fn()\n        HERE\n    end\nend\n', 'a closure in a task': 'fn main()\n    spawn(ambient) fn()\n        hand(1, fn(x: i64)\n            HERE\n        end)\n    end\nend\n',
    'a task in a `test`': 'test "a" performs sync\n    spawn(ambient) fn()\n        HERE\n    end\nend\n', 'a closure in a `test`': 'test "a"\n    hand(1, fn(x: i64)\n        HERE\n    end)\nend\n',
    'a closure in a task in a `test`': 'test "a" performs sync\n    spawn(ambient) fn()\n        hand(1, fn(x: i64)\n            HERE\n        end)\n    end\nend\n',
    'a closure in a closure in a task': 'fn main()\n    spawn(ambient) fn()\n        hand(1, fn(x: i64)\n            hand(2, fn(y: i64)\n                HERE\n            end)\n        end)\n    end\nend\n',
    'a task in a closure': 'fn main()\n    hand(1, fn(x: i64)\n        spawn(ambient) fn()\n            HERE\n        end\n    end)\nend\n',
    'a closure in a task in a closure': 'fn main()\n    hand(1, fn(x: i64)\n        spawn(ambient) fn()\n            hand(2, fn(y: i64)\n                HERE\n            end)\n        end\n    end)\nend\n',
    'a closure that returns a Result, in a task': 'fn main()\n    spawn(ambient) fn()\n        hand_result(1, fn(x: i64) -> Result<i64>\n            HERE\n            return Ok(x)\n        end)\n    end\nend\n',
    'a closure in a `defer`': 'fn main()\n    defer hand(1, fn(x: i64)\n        HERE\n    end)\nend\n', 'a closure in a `defer` of a task': 'fn main()\n    spawn(ambient) fn()\n        defer hand(1, fn(x: i64)\n            HERE\n        end)\n    end\nend\n',
    # A binding of the function's name hides it where the binding is in scope, and nowhere else.
    **{f'a function handed over beside {what}': 'fn main()\n' + lines + 'end\nfn a(n: i64) -> i64\n    HERE\n    return n\nend\n' for what, lines in {
        'a closure with a parameter of its name': '    hand_value(1, a)\n    hand_value(2, fn(a: i64) -> i64 return a + 1 end)\n', 'a later local of its name': '    hand_value(1, a)\n    const a = 3\n    println(a)\n',
        'a local of its name in a block': '    if get(1).ok\n        const a = 3\n        println(a)\n    end\n    hand_value(1, a)\n', 'a loop over its name': '    for a in 0 .. 2\n        println(a)\n    end\n    hand_value(1, a)\n',
        'an arm that binds its name': '    if const Ok(a) = get(1)\n        println(a)\n    end\n    hand_value(1, a)\n'}.items()},
    **{f'a function called beside {what}': 'fn use(n: i64)\n    println(a(n))\nend\n' + lines + 'fn a(n: i64) -> i64\n    HERE\n    return n\nend\n' for what, lines in {
        'a local of its name, handed over': 'fn main()\n    use(1)\n    const a = 3\n    hand(a, use_up)\nend\n', 'a parameter of its name, handed over': 'fn other(a: i64)\n    hand(a, use_up)\nend\nfn main()\n    use(1)\n    other(2)\nend\n',
        'a loop over its name, handed over': 'fn main()\n    use(1)\n    for a in 0 .. 2\n        hand(a, use_up)\n    end\nend\n'}.items()},
    'what a `spawn` runs': body('fn a(n: i64)', use='spawn(ambient) a(1)'), 'what a `spawn` runs, with a Result': body('fn a(n: i64) -> Result<void>', '    return Ok()\n', 'spawn(ambient) a(1)'),
    'a stand-in': STEP, 'a stand-in with no return type': body('@derive(Destroy)\nstruct Held\n    n: i64\nend\nfn Held_destroy(self: *Held)', use='mut v: Vec<Held> = Vec.new(ambient, 2)\n    v.push(Held { n: 1 })'),
    'a `with arena`': body('fn a(n: i64) -> i64\n    with arena(64 * 1024) as w', '    end\n' + BACK), 'a loop': body('fn a(n: i64) -> i64\n    for i in 0 .. 2', '    end\n' + BACK), 'a function called above it': 'fn main()\n    println(a(1))\nend\nfn a(n: i64) -> i64\n    HERE\n    return n\nend\n',
}


def with_allocs(decls):
    return re.sub(r'(?m)^((?:generic )?fn a(?:<T>)?\(.*?\)(?: -> [\w<>]+)?)$', r'\1 allocs', decls)


def with_result(decls):
    """The function of the form declared `-> Result<T>`, and its callers, which then read one."""
    decls = re.sub(r'(?m)^((?:generic )?fn (?:a|S_go)(?:<T>)?\(.*?\)) -> (\w+)$', r'\1 -> Result<\2>', decls)
    decls = re.sub(r'(?m)^(    )return (?!Ok)(.+)$', r'\1return Ok(\2)', decls)
    return re.sub(r'(?<!fn )\b(a(?:<\w+>)?\(\w+\)|s\.go\(\))(?!\?)', r'\1?', decls).replace('fn use(n: i64)\n    println(a(n)?)', 'fn use(n: i64) -> Result<void>\n    println(a(n)?)\n    return Ok()').replace('    use(1)', '    use(1)?')


OWN, WITH = 'mut arena = Arena.new(64 * 1024)\n    defer arena.destroy()\n    ', 'with arena(64 * 1024) as w\n    '
LOST, WIDE = 'mut r = get(1)\n    r = get(2)\n    println(r.ok)', 'const u: u64 = 3\n    const q: i64 = u\n    println(q)'
TAKEN, SHOWN, MADE = 'const q: i64 = get(1)', 'println(f"{get(1).ok}")', 'println(mk(2))'
# {what is refused: [(what in its text offers a form, the statement with the form, the change of the declarations)]}
OFFERS = {
    LOST: [(r'`r\?`(?! \(once)', LOST.replace('r = get(2)', 'println(r?)\n    r = get(2)'), None), (r'`r\?` \(once', LOST.replace('r = get(2)', 'println(r?)\n    r = get(2)'), with_result),
           (r'`r \?\? …`', LOST.replace('r = get(2)', 'println(r ?? 3)\n    r = get(2)'), None), (r'`r\.ok`', LOST.replace('r = get(2)', 'println(r.ok)\n    r = get(2)'), None)],
    WIDE: [(r'`\?`(?! \(once)', WIDE.replace('= u\n', '= checked(u)?\n'), None), (r'`\?` \(once', WIDE.replace('= u\n', '= checked(u)?\n'), with_result), (r'`\?\?`', WIDE.replace('= u\n', '= checked(u) ?? 4\n'), None)],
    TAKEN + '\n    println(q)': [(r'`\?`(?! \(once)', TAKEN + '?\n    println(q)', None), (r'`\?` \(once', TAKEN + '?\n    println(q)', with_result), (r'`\?\?`', TAKEN + ' ?? 3\n    println(q)', None)],
    SHOWN: [(r'mut arena = Arena\.new', OWN + SHOWN, None), (r'with arena\(', WITH + SHOWN + '\n    end', None), (r'add `allocs`', SHOWN, with_allocs)],
    MADE: [(r'with arena\(', WITH + MADE + '\n    end', None), (r'add `allocs`', MADE, with_allocs)],
}
offered = 0
for where, decls in BODIES.items():
    for statement, forms in OFFERS.items():
        said = refusal(statement, AROUND + decls)
        if not said:
            # (A lost Result in what a `defer` runs is not looked for.)
            if statement not in (SHOWN, MADE) and not (statement == LOST and 'a `defer`' in where):
                fail(f'in {where}, `{statement}` is accepted')
            continue
        offers = [(form, change) for sign, form, change in forms if re.search(sign, said)]
        if not offers:
            fail(f'in {where}, `{statement.split(chr(10))[0]}` is told nothing that it can write:\n    {said[:600]}')
        for form, change in offers:
            offered += 1
            again = refusal(form, AROUND + (change(decls) if change else decls))
            if again:
                fail(f'in {where}, `{statement.split(chr(10))[0]}` is told a form that is refused there:\n    {said[:400]}\n    and then:\n    {again[:400]}')

# The texts of src/ with something in backticks: read by a row, or without advice, or in NOT_FOLLOWED.
# What begins a clause and orders nothing. A word that isn't here is taken for an order, and so is a new one.
NO_ORDER = set("""a an the it its this that these those they their there here he which what who whose where when while whether why
how because since if unless until before after as at by for from in into of on out over through to under with without inside
outside against and or but so nor not no none nothing never only even such each every any both one two something another
neither once is are was were be been had did can cannot could may must would will blitz e g c i""".split())


def texts(line):
    """The texts of a line of code. What `concat` or an f-string joins is one, with \0 where a value goes."""
    out, i, last = [], 0, None
    while i < len(line) and line[i:i + 2] != '//':
        char = re.match(r"'(\\.|[^'\\])'", line[i:])
        if char:
            i += char.end()
        elif line[i] == '"':
            text = re.match(r'"((?:[^"\\]|\\.)*)', line[i:]).group(1)
            j = i + len(text) + 2
            plain = text.replace('\\"', '"').replace('\\n', '\n').replace('\\\\', '\\')
            if re.search(r'\bf$', line[:i]):
                plain = re.sub(r'\{[^{}]*\}', '\0', plain)
            between = line[last:i] if last is not None else ''
            if 'concat(' in between and not re.search(r'\b(return|if|else|elif|end)\b| = ', between):
                out[-1] += '\0' + plain
            else:
                out.append(plain)
            i = last = j
        else:
            i += 1
    return out


def advises(text):
    """May @text say what to write? It does not where no clause of it begins with an order, and all it quotes is names."""
    text = re.sub(r'^\0?\s*(E_\w+|[A-Z]\d+(-\w)?): ', '', text)
    # (A text may begin inside a quotation: its first backtick then closes one.)
    at = text.index('`')
    closes = (at > 0 and text[at - 1] not in ' (\n"\'—[/') or text[at + 1:at + 2] in tuple(' .,;:)\n—\'')
    parts = text.split('`')
    prose, quoted = ' ` '.join(parts[closes::2]), parts[1 - closes::2]
    if any(not re.fullmatch(r'[\w@\0*&?:]*', q) for q in quoted) or re.search(r'\b(forms?|written|spell(ed|s)?)\b', prose):
        return True
    # (An order may stand inside a clause: "this method must have the signature".)
    if re.search(r'\bmust\b', prose):
        return True
    for clause in re.split(r'[.;:,()\n—]|\s-\s|\b(?:or|and|then|so|but)\b', prose, flags=re.I):
        word = re.match(r"[\s'\"]*([A-Za-z@]+)", clause)
        # (A quoted word is the verb of "and `match` it".)
        if re.match(r'\s*` +(it|its|them|the|a|an|on)\b', clause):
            return True
        # (An order is the verb alone, and `holds` or `lines` is none.)
        if word and word.group(1).lower() not in NO_ORDER and not re.fullmatch(r'[a-z]{2,}[^sui]s', word.group(1)):
            return True
    return False


said = '\n'.join(' '.join(one.split()) for one in read)
asked, there, plain, left = 0, 0, 0, {}
elsewhere = [piece for pieces in FOLLOWED_IN.values() for piece in pieces]
for test, pieces in FOLLOWED_IN.items():
    asks = open(f'{REPO}/{test}').read().replace('\\`', '`')
    for piece in pieces:
        if piece not in asks:
            fail(f'{test} asks for no text with {piece!r}, so FOLLOWED_IN is wrong there')
for path in sorted(glob.glob(REPO + '/src/*.blz')):
    name, doc = path.split('/')[-1], False
    # (std_decls.blz holds numbers in a code of their own, and a `_test` file is no part of the compiler.)
    if name == 'std_decls.blz' or name.endswith('_test.blz'):
        continue
    for i, line in enumerate(open(path).read().split('\n')):
        doc = doc or line.startswith('@doc(')
        if doc:
            doc = not re.match(r'\)|@doc\(.*\)$', line)
            continue
        for text in texts(line):
            if '`' not in text:
                continue
            parts = [' '.join(part.split()) for part in text.split('\0')]
            longest = max(parts, key=len)
            if len(longest) >= 8 and longest in said and re.search('.{0,300}?'.join(map(re.escape, parts)), said):
                asked += 1
            elif any(piece in text.replace('\0', '') or piece in text for piece in elsewhere):
                there += 1
            elif advises(text):
                left.setdefault(name, []).append((mark(text), i + 1, text))
            else:
                plain += 1
for name in sorted(set(left) | set(NOT_FOLLOWED)):
    before = collections.Counter(NOT_FOLLOWED.get(name, '').split())
    for its_mark, line, text in left.get(name, []):
        if before[its_mark]:
            before[its_mark] -= 1
            continue
        fail(f'src/{name}:{line} has a text with a form in backticks that no row reads, new or changed: {text!r}\n'
             "    Add to ROWS in test/api_test_hints_followed.sh ('the statement that is refused', {'each text in backticks': 'the statement that follows it  //> what it prints', or Only('why it orders nothing')})")
    gone = ' '.join(before.elements())
    if gone:
        fail(f'{gone}: no text of src/{name} without a row has this mark now. Delete it from NOT_FOLLOWED, in test/api_test_hints_followed.sh')
if failed:
    sys.exit(1)
print(f'ok: {len(ROWS)} refusals, {sum(map(len, followed.values()))} different forms that they name, and each compiles and prints what its row says; {offered} forms offered in {len(BODIES)} kinds of body, and each compiles there; of {asked + there + plain + sum(map(len, left.values()))} texts with something in backticks {asked} are read by a row, {there} are followed by another test, {plain} give no advice, and {sum(map(len, left.values()))} are followed by nothing')
ASK
python3 ask.py "$BLITZC" "$REPO" || exit 1
