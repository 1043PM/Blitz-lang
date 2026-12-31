import app


# EVIDENCE(empty-refused): the empty name raises
def test_empty():
    try:
        app.greet("")
    except ValueError:
        return
    assert False


# EVIDENCE(once): the greeting holds one "Hello"
def test_once():
    assert app.greet("a").count("Hello") == 1
