def version:
  if type != "string" or length > 128 or test("[\r\n]") then error("invalid OCI version") else . end
  | capture("^(?<major>0|[1-9][0-9]*)\\.(?<minor>0|[1-9][0-9]*)\\.(?<patch>0|[1-9][0-9]*)(?:-(?<pre>[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?$")
  | if (.pre // "") != "" and any(.pre|split(".")[]; test("^[0-9]+$") and test("^0[0-9]")) then error("leading zero in prerelease") else . end;
def numeric: [length, .];
def key:
  version | [(.major|numeric),(.minor|numeric),(.patch|numeric),
    (if (.pre // "") == "" then [1] else [0, (.pre|split(".")|map(if test("^[0-9]+$") then [0,length,.] else [1,.] end))] end)];
def valid: [try version catch empty] | length==1;
.version as $v | ($v|version) as $parsed | .candidate as $candidate
| if ($candidate|test("^sha256:[a-f0-9]{64}$")|not) then error("invalid candidate digest") else . end
| if .exact != null and .exact != $candidate then error("exact tag already exists with another digest") else . end
| . as $state
| [(.tags[] | select(valid)), $v] | unique as $versions
| ($parsed.pre // "") as $pre
| (if $pre != "" then ["dev"] else [($parsed.major+"."+$parsed.minor),"latest"] end) as $eligible
| [ $eligible[] as $alias
    | ($state.aliases[$alias] // {digest:null}) as $old
    | if $old.digest != null and (($old.version // "" | valid)|not) then error("ambiguous alias: "+$alias) else . end
    | ($versions | map(select(if $alias=="dev" then (version.pre // "")!=""
        elif $alias=="latest" then (version.pre // "")==""
        else version | (.pre // "")=="" and (.major+"."+.minor)==$alias end)) | sort_by(key) | last) as $highest
    | select($highest == $v)
    | select($old.digest == null or ($old.version|key) <= ($v|key))
    | $alias ] as $promote
| {version:$v,candidate:$candidate,write_exact:($state.exact==null),promote:$promote,
   preserve:($state.aliases|with_entries(select(.key as $k | $promote|index($k)|not)))}
