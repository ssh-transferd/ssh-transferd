def version_key: gsub("p"; ".") | split(".") | map(tonumber);
def stable_release($branch):
  [$alpine[0].release_branches[] | select(.rel_branch==$branch) | .releases[]? | .version
   | select(type=="string") | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))]
  | if length==0 then error("No stable Alpine release for "+$branch) else max_by(version_key) end;
def pin($value):
  if ($value|test("^[0-9]+\\.[0-9]+\\.[0-9]+(?:@sha256:[a-f0-9]{64})?$"))|not then error("Invalid Alpine base pin") else
    ($value|split("@")) as $parts | ($parts[0]|split(".")|.[0:2]|join(".")) as $series
    | {version:$parts[0],digest:($parts[1] // null),branch:("v"+$series),latest_in_branch:stable_release("v"+$series)}
  end;
def upstream($html;$prefix;$shape;$suffix):
  [$html | match("href=[\"'][^\"']*"+$prefix+"(?<version>"+$shape+")"+$suffix+"[\"']";"g")
   | .captures[] | select(.name=="version") | .string] | unique
  | if length==0 then error("No stable upstream archives for "+$prefix) else max_by(version_key) end;
($alpine[0].latest_stable) as $latest_branch
| if ($latest_branch|type)!="string" or ($latest_branch|test("^v[0-9]+\\.[0-9]+$")|not) then error("Invalid latest stable branch") else . end
| stable_release($latest_branch) as $latest
| {server:pin($server),client:pin($client)} as $pins
| ([$pins[].branch,$latest_branch]|unique) as $branches
| ($packages|split("\n")|map(select(length>0)|split("\t")
    | if length!=4 or (.[3]|test("^[0-9][0-9A-Za-z._+~:-]*$")|not) then error("Invalid APK version row")
      else {branch:.[0],architecture:.[1],package:.[2],version:.[3]} end)) as $rows
| [
    {component:"OpenSSH",package:"openssh-server",upstream:{version:upstream($openssh;"openssh-";"[0-9]+\\.[0-9]+p[0-9]+";"\\.tar\\.gz"),source:"https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/"}},
    {component:"rsync",package:"rsync",upstream:{version:upstream($rsync;"rsync-";"[0-9]+\\.[0-9]+\\.[0-9]+";"\\.tar\\.gz"),source:"https://download.samba.org/pub/rsync/"}},
    {component:"BusyBox",package:"busybox",upstream:{version:upstream($busybox;"busybox-";"[0-9]+\\.[0-9]+\\.[0-9]+";"\\.tar\\.bz2"),source:"https://busybox.net/downloads/"}},
    {component:"OpenSSL",package:"openssl",upstream:{version:upstream($openssl;"openssl-";"[0-9]+\\.[0-9]+\\.[0-9]+";"\\.tar\\.gz"),source:"https://openssl-library.org/source/"}}
  ]
| map(. as $component | .packages=[
    $branches[] as $branch | ["x86_64","aarch64"][] as $arch
    | [$rows[]|select(.branch==$branch and .architecture==$arch and .package==$component.package)]
    | if length!=1 then error("Missing or ambiguous APK: "+$component.package+" "+$branch+" "+$arch) else .[0]|del(.package) end
  ]) as $components
| {checked_at:$checked_at,alpine:{latest_stable_branch:$latest_branch,latest_stable:$latest,pins:$pins,
    update_available:any($pins[]; (.version|version_key)<(.latest_in_branch|version_key) or (.version|version_key)<($latest|version_key))},components:$components}
