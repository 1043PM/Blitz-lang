# EVIDENCE(greets): greet puts the name in what it returns
def greet(name):
    if not name:
        raise ValueError("no name")
    return f"Hello, {name}" + mark()


# PROOF(ends-mark): greet has one return, and it ends with what mark gives.
# It assumes that nobody replaces mark.
@cache
def mark():
    return "!"
