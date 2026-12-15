select(type=="string" and length<=128) | select(test("[\r\n]")|not)
| select(test("^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\\.[0-9A-Za-z-]+)*)?$"))
| select((split("-")[0]|length)>0)
| select((capture("^[0-9]+\\.[0-9]+\\.[0-9]+(?:-(?<pre>.*))?$").pre // "" | split(".") | any(.[]; test("^[0-9]+$") and test("^0[0-9]")))|not)
