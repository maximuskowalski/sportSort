#!/usr/bin/env bash
# https://github.com/maximuskowalski/sportSort/blob/main/sportSort.sh
# All-season edition. The original MIT license is included below.
# MIT License
#
# Copyright (c) 2023 Max Kowalski
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

set -euo pipefail

usage() {
    cat <<'HELP'
Usage: bash sportSort.sh [--dry-run | --apply] [--autopulse | --no-autopulse] [--config FILE]
       bash sportSort.sh [--dry-run | --apply] [--autopulse | --no-autopulse] SOURCE FINAL_FOLDER

With no paths, read sportSort.conf beside this script. For compatibility,
configured runs move files unless dry_run=true or --dry-run is specified.
With two paths, skip the config and preview unless --apply is specified.
Unrecognized games stay in place unless man_dst_dir is configured.
Scans MKV, MP4, TS, MPG, SRT and EDL files, ignoring extension case.
Untagged games can use a league folder or a recognized MLB matchup.
--min-age 0 includes newly copied files. Use only with completed recordings.
--autopulse queues changed season folders after moving. Default endpoint:
http://127.0.0.1:2875/triggers/autoscan. Set AUTOPULSE_URL to the API base
URL, and optionally AUTOPULSE_USERNAME, AUTOPULSE_PASSWORD and AUTOPULSE_ROOT.
--no-autopulse disables all requests for this run. Preview never sends requests.
HELP
}

die() { printf 'sportSort: %s\n' "$*" >&2; exit 1; }
script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
config='' mode='' man_dst_dir='' log_file_dir='' webhook_url=''
min_age_minutes=1
age_override=''
default_league=''
date_order=DMY
season_mode=auto
dry_run=false
autopulse_override=''
autopulse_enabled=false
autopulse_url=${AUTOPULSE_URL:-http://127.0.0.1:2875}
autopulse_username=${AUTOPULSE_USERNAME:-}
autopulse_password=${AUTOPULSE_PASSWORD:-}
autopulse_root=${AUTOPULSE_ROOT:-}
autopulse_mode=folder

while (( $# )); do
    case "$1" in
        --help|-h) usage; exit 0 ;;
        --dry-run|-n) mode=true ;;
        --apply) mode=false ;;
        --min-age) (( $# >= 2 )) || die 'Missing age in minutes.'; age_override=$2; shift ;;
        --autopulse) autopulse_override=true ;;
        --no-autopulse) autopulse_override=false ;;
        --config) (( $# >= 2 )) || die 'Missing config path.'; config=$2; shift ;;
        --) shift; break ;;
        -*) die "Unknown option $1. See --help." ;;
        *) break ;;
    esac
    shift
done

if (( $# == 2 )) && [[ -z $config ]]; then
    src_dir=$1
    dst_dir=$2
    dry_run=true
elif (( $# == 0 )); then
    config=${config:-"$script_dir/sportSort.conf"}
    [[ -r $config ]] || die "Missing $config. Pass SOURCE FINAL_FOLDER or see --help."
    # shellcheck source=/dev/null
    source "$(realpath -e -- "$config")"
else
    usage >&2
    exit 1
fi
dry_run=${mode:-$dry_run}
min_age_minutes=${age_override:-$min_age_minutes}
autopulse_enabled=${autopulse_override:-$autopulse_enabled}
[[ $dry_run == true || $dry_run == false ]] || die 'dry_run must be true or false.'
[[ $min_age_minutes =~ ^[0-9]+$ ]] || die 'min_age_minutes must be a nonnegative integer.'
[[ $date_order == MDY || $date_order == DMY ]] || die 'date_order must be DMY or MDY.'
[[ $season_mode == auto || $season_mode == calendar ]] || die 'season_mode must be auto or calendar.'
case ${default_league^^} in
    '') ;;
    MLB|NHL|NBA|NFL) default_league=${default_league^^} ;;
    EPL|'ENGLISH PREMIER LEAGUE') default_league='English Premier League' ;;
    'LA LIGA'|'SPANISH LA LIGA') default_league='Spanish La Liga' ;;
    *) die 'Unsupported default_league. Use MLB, NHL, NBA, NFL, EPL or La Liga.' ;;
esac
[[ -n ${src_dir:-} && -d $src_dir ]] || die 'Set src_dir to an existing folder.'
[[ -n ${dst_dir:-} ]] || die 'Set dst_dir to the final folder.'
src_dir=$(realpath -e -- "$src_dir")
dst_dir=$(realpath -m -- "$dst_dir")
[[ $src_dir != / ]] || die 'Choose a sports folder as the source.'
[[ $autopulse_enabled == true || $autopulse_enabled == false ]] || die 'autopulse_enabled must be true or false.'
if [[ $autopulse_enabled == true ]]; then
    case "$autopulse_mode" in
        folder) pulse_trigger=autoscan; pulse_param=dir ;;
        file)   pulse_trigger=manual; pulse_param=path ;;
        *) die 'autopulse_mode must be folder or file.' ;;
    esac
    [[ $autopulse_url =~ ^https?://[^/@?#[:space:]]+(/[^?#[:space:]]*)?$ ]] ||
        die 'Set autopulse_url to the HTTP(S) base URL without credentials or query parameters.'
    [[ -z $autopulse_password || -n $autopulse_username ]] || die 'Set autopulse_username with the password.'
    [[ $autopulse_username != *:* ]] || die 'AutoPulse usernames cannot contain a colon.'
    autopulse_root=${autopulse_root:-$dst_dir}
    [[ $autopulse_root == /* ]] || die 'autopulse_root must be an absolute path inside AutoPulse.'
    if [[ $dry_run == false ]]; then
        command -v curl >/dev/null || die 'Install curl to use AutoPulse.'
    fi
fi
if [[ -n $man_dst_dir ]]; then
    man_dst_dir=$(realpath -m -- "$man_dst_dir")
    [[ $man_dst_dir != "$src_dir" && $man_dst_dir != "$dst_dir" ]] ||
        die 'Use a separate folder for manual review.'
fi
if [[ $dry_run == false && -n $log_file_dir ]]; then
    mkdir -p -- "$log_file_dir"
    touch -- "$log_file_dir/sportSort.log" "$log_file_dir/sportSort_filename.log"
fi

log() {
    printf '%s\n' "$*"
    if [[ $dry_run == false && -n $log_file_dir ]]; then
        printf '%s\n' "$*" >>"$log_file_dir/sportSort.log"
    fi
}

send_notification() {
    [[ -n $webhook_url && $webhook_url != 'discord://12345678901234567890/abcdefghijklmnopqrstuvwxyz' ]] || return 0
    apprise "$webhook_url" --title sportSort --body "$1" ||
        log "Warning: Apprise failed for $1"
}

# NHL abbreviations from sportSort, including its CHC alias.
declare -A nhl_team_names_map=(
    [ANA]="Anaheim Ducks"
    [ARI]="Arizona Coyotes"
    [BOS]="Boston Bruins"
    [BUF]="Buffalo Sabres"
    [CGY]="Calgary Flames"
    [CAR]="Carolina Hurricanes"
    [CHC]="Carolina Hurricanes"
    [CHI]="Chicago Blackhawks"
    [COL]="Colorado Avalanche"
    [CBJ]="Columbus Blue Jackets"
    [DAL]="Dallas Stars"
    [DET]="Detroit Red Wings"
    [EDM]="Edmonton Oilers"
    [FLA]="Florida Panthers"
    [LAK]="Los Angeles Kings"
    [MIN]="Minnesota Wild"
    [MTL]="Montreal Canadiens"
    [NSH]="Nashville Predators"
    [NJD]="New Jersey Devils"
    [NYI]="New York Islanders"
    [NYR]="New York Rangers"
    [OTT]="Ottawa Senators"
    [PHI]="Philadelphia Flyers"
    [PIT]="Pittsburgh Penguins"
    [SJS]="San Jose Sharks"
    [SEA]="Seattle Kraken"
    [STL]="St. Louis Blues"
    [TBL]="Tampa Bay Lightning"
    [TOR]="Toronto Maple Leafs"
    [VAN]="Vancouver Canucks"
    [VGK]="Vegas Golden Knights"
    [WSH]="Washington Capitals"
    [WPG]="Winnipeg Jets"
)

# Each parser works on the basename of ONE recording. Remove recognized spans
# as we go so dates, season labels and quality tags never become team names.
league_re='(^|[^[:alnum:]])(MLB|NBA|NHL|NFL|EPL|(English[ -]+)?Premier[ -]+League|(Spanish[ -]+)?La[ -]*Liga)([^[:alpha:]]|$)'
identify_league() {
    local alias='' folder=$parent label
    if [[ $name =~ $league_re ]]; then
        alias=${BASH_REMATCH[2]}
        labeled=true
        name=${name/"$alias"/ }
    else
        # Only accept whole folder labels within the selected source tree.
        # Never take the date or season from an ancestor directory.
        while [[ -n $folder ]]; do
            label=${folder##*/}
            label=${label//[._]/ }
            if [[ $label =~ $league_re && ${BASH_REMATCH[2]} == "$label" ]]; then
                alias=$label
                break
            fi
            [[ $folder != "$src_dir" ]] || break
            folder=${folder%/*}
        done
    fi
    case "$alias" in
        MLB|NBA|NHL|NFL) league=${alias^^} ;;
        EPL|*Premier*) league='English Premier League' ;;
        *Liga) league='Spanish La Liga' ;;
    esac
}

# Require two team matches. Use full names for ambiguous nicknames such as
# Giants, Rangers and Cardinals, which can also refer to other sports.
is_mlb_team() {
    local team=${1,,}
    team=${team//\'/}
    team=${team//’/}
    case "$team" in
        'new york yankees'|'ny yankees'|yankees|nyy|'new york mets'|'ny mets'|mets|nym) ;;
        'oakland as'|'oakland athletics'|'kansas city athletics'|'philadelphia athletics'|athletics|as) ;;
        'boston red sox'|'red sox'|'chicago white sox'|'white sox'|'chicago cubs'|cubs) ;;
        'baltimore orioles'|orioles|'toronto blue jays'|'blue jays'|'tampa bay rays'|'tampa bay devil rays'|'devil rays'|rays) ;;
        'cleveland guardians'|'cleveland indians'|guardians|indians|'detroit tigers'|tigers|'kansas city royals'|royals|'minnesota twins'|twins) ;;
        'texas rangers'|'houston astros'|astros|'seattle mariners'|mariners|'california angels'|'anaheim angels'|'los angeles angels'|'la angels'|angels) ;;
        'atlanta braves'|'milwaukee braves'|'boston braves'|braves|'florida marlins'|'miami marlins'|marlins|'philadelphia phillies'|phillies) ;;
        'washington nationals'|nationals|'montreal expos'|expos|'washington senators'|'milwaukee brewers'|brewers) ;;
        'cincinnati reds'|reds|'pittsburgh pirates'|pirates|'st louis cardinals'|'saint louis cardinals'|'st louis browns') ;;
        'arizona diamondbacks'|diamondbacks|'colorado rockies'|rockies|'san diego padres'|padres|'san francisco giants'|'sf giants') ;;
        'los angeles dodgers'|'brooklyn dodgers'|'la dodgers'|dodgers) ;;
        *) return 1 ;;
    esac
}

# For year-last and old split dates, switch automatically if unambiguous.
day_month() {
    local first=$((10#$1)) second=$((10#$2))
    if (( second > 12 )) || { (( first <= 12 )) && [[ $date_order == MDY ]]; }; then
        mm=$first dd=$second
    else
        dd=$first mm=$second
    fi
}

# A date can appear before or after the matchup. Include a numeric boundary
# so the trailing year of a range is never mistaken for a two-digit month.
yr='[12][0-9]{3}'
ymd="(^|[^0-9])(($yr)[ -]+([0-9]{1,2})[ -]+([0-9]{1,2}))([^0-9]|\$)"
compact="(^|[^0-9])(($yr)([0-9]{2})([0-9]{2}))([^0-9]|\$)"
dmy="(^|[^0-9])(([0-9]{1,2})[ -]+([0-9]{1,2})[ -]+($yr))([^0-9]|\$)"
range="(^|[^[:alnum:]])([Ss]?($yr)[ -]+($yr|[0-9]{2}))([^[:alnum:]]|\$)"
range_pair="(^|[^[:alnum:]])([Ss]?($yr)-($yr|[0-9]{2})[ -]+([0-9]{1,2})[ -]+([0-9]{1,2}))([^0-9]|\$)"
single="(^|[^[:alnum:]])([Ss]?($yr))([^[:alnum:]]|\$)"
pair='(^|[ -])([0-9]{1,2})[ -]+([0-9]{1,2})[ -]*$'

is_season_range() {
    local next=$(($1+1))
    [[ $2 == "$next" || $2 == "${next: -2}" ]]
}

parse_date_and_season() {
    local yyyy='' mm='' dd='' span='' first='' last='' found=''
    # A range followed immediately by MM.DD uses the appropriate half of
    # the season. A plain date like 2009-10-03 has one fewer field.
    if [[ $name =~ $range_pair ]] && is_season_range "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"; then
        span=${BASH_REMATCH[2]} first=${BASH_REMATCH[3]}
        mm=$((10#${BASH_REMATCH[5]})) dd=$((10#${BASH_REMATCH[6]}))
        yyyy=$((first + (mm < 7)))
        season="$first-$((first+1))"
    elif [[ $name =~ $ymd || $name =~ $compact ]]; then
        span=${BASH_REMATCH[2]} yyyy=${BASH_REMATCH[3]}
        mm=$((10#${BASH_REMATCH[4]})) dd=$((10#${BASH_REMATCH[5]}))
    elif [[ $name =~ $dmy ]]; then
        span=${BASH_REMATCH[2]} yyyy=${BASH_REMATCH[5]}
        day_month "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"
    fi
    if [[ -n $span ]]; then
        name=${name/"$span"/ }
        # Reject two potential game dates rather than guessing which is real.
        if [[ $name =~ $ymd || $name =~ $compact || $name =~ $dmy ]]; then
            reason='multiple dates'; return 1
        fi
    fi

    # Parse an independent season token after removing the complete date.
    # This also handles 1999-00, 2019.2020, Season 2021 and S2022.
    if [[ -z $season && $name =~ $range ]]; then
        found=${BASH_REMATCH[2]} first=${BASH_REMATCH[3]} last=${BASH_REMATCH[4]}
        if is_season_range "$first" "$last"; then
            season="$first-$((first+1))"
            name=${name/"$found"/ }
        fi
    fi
    if [[ -z $season && $name =~ $single ]]; then
        found=${BASH_REMATCH[2]} season=${BASH_REMATCH[3]}
        name=${name/"$found"/ }
    fi

    # Historical sportSort style: NHL.RS.2017.Teams.vs.Teams.31.12
    if [[ -z $yyyy && -n $season && $name =~ $pair ]]; then
        span=${BASH_REMATCH[0]}
        day_month "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
        name=${name%"$span"}
        yyyy=${season%-*}
        if [[ $season == *-* ]]; then
            if (( mm < 7 )); then yyyy=${season#*-}; fi
        else
            # A standalone year in this format is part of the event date.
            season=''
        fi
    fi
    if [[ -z $yyyy ]]; then reason='missing date'; return 1; fi
    printf -v game_date '%04d-%02d-%02d' "$yyyy" "$mm" "$dd"
    if ! date -u -d "$game_date" +%F >/dev/null 2>&1; then
        reason="invalid date $game_date"; return 1
    fi
    if [[ -n $league ]]; then choose_season; fi
}

choose_season() {
    [[ -z $season ]] || return 0
    local yyyy=${game_date:0:4} mm=$((10#${game_date:5:2})) first
    if [[ $league == MLB || $season_mode == calendar ]]; then
        season=$yyyy
    else
        first=$((yyyy - (mm < 7)))
        season="$first-$((first+1))"
    fi
}

# Keep the old release variants, but match whole metadata fields. In
# particular, a fragment such as "BS" must never eat part of a team name.
clean_metadata() {
    sed -E '
        s/^( *sportsnet[ -]+)//I
        s/\bs([12][0-9]{3})e[0-9]+\b/ S\1 /gI
        s/\b(ice hockey|stats|hz[12] german)\b/ /gI
        s/([ -]+)([0-9]{3,4}[pi][[:alnum:]]*|4K|UHD|A?HDTV|WEB([ -]?(DL|Rip))?|[hx] ?26[45]|HEVC|AV1|AAC[0-9]*|PROPER|REPACK)([ -].*|$)/ /I
        s/[ -]+(ATTSN-PT|ATT-PT|ATT-RM|NBCSCH|NBCSC|MSG|TNT|ESPN[0-9]?|TSN ?[0-9]?|SNE?|RootS|NESN|BSSW|BSMW|BSDET|BSSC|Home Feed|Away Feed|National Feed)([ -].*|$)/ /I
        s/\b(regular[ -]+season|pre[ -]?season|post[ -]?season|divisional[ -]+round|wild[ -]?card([ -]round)?|world[ -]+series|el[ -]+clasico|tailgate[ -]+takedown|playoffs?|finals|ALCS|NLCS|ALDS|NLDS|ALWC|NLWC|RS|season)\b/ /gI
        s/\b((week|wk|round|matchday|game|gm|g|part|hz)[ -]*[0-9]+|s[0-9]{1,3}e[0-9]+)\b/ /gI
        s/ +/ /g
    ' <<<"$name"
}

format_team() {
    local team=$1 word out='' code=${1^^}
    local -a words
    if [[ $league == NHL && $code =~ ^[A-Z]{3}$ && -n ${nhl_team_names_map[$code]:-} ]]; then
        formatted=${nhl_team_names_map[$code]}
        return
    fi
    read -r -a words <<<"$team"
    for word in "${words[@]}"; do
        case "${word,,}" in
            fc|cf|afc|ac|cd|rc|rcd|ud|ny|la|okc|uk|us) word=${word^^} ;;
            st) word='St.' ;;
            *)
                if [[ $word == "${word,,}" || ( $word == "${word^^}" && ${#word} -gt 3 ) ]]; then
                    word=${word,,}
                    word=${word^}
                fi ;;
        esac
        out+="${out:+ }$word"
    done
    formatted=$out
}

parse_matchup() {
    local text=${name//-/ } left right formatted
    local delimiter=' ([Vv][Ss]?|[Vv][Ee][Rr][Ss][Uu][Ss]|[Aa][Tt]) '
    text=${text//@/ vs }
    while [[ $text == *'  '* ]]; do text=${text//  / }; done
    text=${text# }; text=${text% }
    if [[ ! $text =~ $delimiter ]]; then reason='missing matchup'; return 1; fi
    local sep=${BASH_REMATCH[0]}
    left=${text%%"$sep"*}
    right=${text#*"$sep"}
    if [[ ! $left =~ [[:alpha:]] || ! $right =~ [[:alpha:]] || $right =~ $delimiter ||
          $text =~ (^|[[:space:]])[0-9]{4}([[:space:]]|$) ]]; then
        reason='ambiguous teams'; return 1
    fi
    if [[ -z $league ]]; then
        if is_mlb_team "$left" && is_mlb_team "$right"; then
            league=MLB
        elif [[ -n $default_league ]]; then
            league=$default_league
        else
            reason='unknown league, add a league label or set default_league'
            return 1
        fi
        choose_season
    fi
    format_team "$left"; team1=$formatted
    format_team "$right"; team2=$formatted
}

# Queue only the successful library destinations. Preview prints the same
# plan without opening a connection. Folder mode collapses an entire batch.
declare -A pulse_paths=()
queue_autopulse() {
    local path=$1
    if [[ $autopulse_mode == folder ]]; then path=${path%/*}; fi
    path="${autopulse_root%/}/${path#"$dst_dir/"}"
    pulse_paths["$path"]=1
}

refresh_autopulse() {
    local path reply auth='' endpoint="${autopulse_url%/}/triggers/$pulse_trigger"
    if [[ $dry_run == false && -n $autopulse_username ]]; then
        # Supply Basic auth on stdin so credentials stay out of curl's argv.
        auth=$(printf '%s:%s' "$autopulse_username" "$autopulse_password" | base64 -w 0)
        auth="header = \"Authorization: Basic $auth\""
    fi
    for path in "${!pulse_paths[@]}"; do
        if [[ $dry_run == true ]]; then
            log "WOULD REFRESH via AutoPulse ($autopulse_mode) $path"
            continue
        fi
        if ! reply=$(curl -q --config - --silent --show-error --globoff \
                --connect-timeout 4 --max-time 15 --get --data-urlencode "$pulse_param=$path" \
                --output /dev/null --write-out '%{http_code}:%{content_type}' \
                "$endpoint" <<<"$auth"); then
            log "AutoPulse unreachable for $path. The recording was moved."
        else
            case "$reply" in
                204:*) log "AutoPulse filtered $path (HTTP 204). Check trigger filters." ;;
                200:application/json*|201:application/json*|202:*)
                    log "AutoPulse queued $path"
                    continue ;;
                *) log "AutoPulse did not confirm $path (HTTP ${reply%%:*}). Check the API URL, credentials and $pulse_trigger trigger." ;;
            esac
        fi
        ((++errors))
    done
}

declare -A planned=()
sorted=0 manual=0 skipped=0 errors=0
move_recording() {
    local source=$1 target=$2 category=$3 key=${2,,} action='MOVE'
    [[ $source != "$target" ]] || return 0
    if [[ -e $target || -L $target || -n ${planned[$key]:-} ]]; then
        log "SKIP (destination already exists or is planned) $source -> $target"
        ((++skipped))
        return
    fi
    if [[ $dry_run == true ]]; then
        action='WOULD MOVE'
    else
        if ! mkdir -p -- "${target%/*}" || ! mv -nT -- "$source" "$target" || [[ -e $source ]]; then
            log "FAILED or target taken: $source -> $target"
            ((++errors))
            return
        fi
    fi
    planned[$key]=1
    if [[ $category == review ]]; then
        ((++manual))
        log "$action (review, $reason) $source -> $target"
        if [[ $dry_run == false ]]; then send_notification "Review ($reason): $source -> $target"; fi
    else
        ((++sorted))
        log "$action $source -> $target"
        if [[ $autopulse_enabled == true ]]; then queue_autopulse "$target"; fi
    fi
}

# Keep subtitle qualifiers outside the matchup parser, including when quality
# tags precede them. Use known language codes so teams like BOS stay intact.
split_sidecar_suffix() {
    local tag prefix
    local subtitle_tag='^(en|eng|english|es|spa|spanish|fr|fre|fra|de|deu|ger|it|ita|pt|por|ja|jpn|ko|kor|zh|chi|zho|ru|rus|ar|ara|nl|nld|dut)(-([a-z]{2}|[0-9]{3}))?$'
    if [[ ${ext,,} == srt ]]; then
        while [[ $stem == *.* ]]; do
            tag=${stem##*.}
            prefix=${stem%.*}
            # CHI can mean the Chicago Blackhawks or a subtitle language.
            if [[ ${prefix,,} =~ (^|[._\ -])(vs|v|at|versus)$ ]]; then break; fi
            if [[ ! ${tag,,} =~ $subtitle_tag && ! ${tag,,} =~ ^(forced|default|sdh|cc|hi|foreign)$ ]]; then
                break
            fi
            ext="$tag.$ext"
            stem=$prefix
        done
    fi
    # A DVR can include the video extension in the sidecar, e.g. game.ts.edl.
    if [[ ${stem,,} =~ \.(mkv|mp4|ts|mpg)$ ]]; then
        ext="${stem##*.}.$ext"
        stem=${stem%.*}
    fi
}

sort_recording() {
    local file=$1 base=${1##*/} stem ext name league='' season='' game_date='' labeled=false
    local parent=${file%/*}
    local team1='' team2='' reason='' review_folder='Unknown Season'
    stem=${base%.*} ext=${base##*.}
    case ${ext,,} in
        srt|edl) split_sidecar_suffix ;;
    esac
    name=${stem//[._]/ }
    name=${name//[\[\]\(\)\{\}]/ }
    shopt -s nocasematch
    identify_league
    shopt -u nocasematch
    # Preserve a previously explicit season on repeat in-place runs.
    if [[ ${parent%/*} == "$dst_dir/$league" && ${parent##*/} == 'Season '* &&
          $stem == "$league - "????-??-??" - "*" vs "* ]]; then
        return 0
    fi
    if [[ $dry_run == false && -n $log_file_dir ]]; then
        printf '%s\n' "$base" >>"$log_file_dir/sportSort_filename.log"
    fi
    name=$(clean_metadata)
    if parse_date_and_season && parse_matchup; then
        local new_name="$league - $game_date - $team1 vs $team2.$ext"
        move_recording "$file" "$dst_dir/$league/Season $season/$new_name" sorted
    elif [[ -n $man_dst_dir && $labeled == true ]]; then
        if [[ -n $season ]]; then review_folder="Season $season"; fi
        move_recording "$file" "$man_dst_dir/$league/$review_folder/$base" review
    else
        log "SKIP ($reason) $file"
        ((++skipped))
    fi
}

# NUL delimiters preserve filenames verbatim. Snapshot and sort the input
# first, so moving a game can never add it to the current run a second time.
scan_source() {
    local -a search=("$src_dir")
    local dir
    for dir in "$dst_dir" "$man_dst_dir"; do
        if [[ $dir == "$src_dir/"* && -d $dir ]]; then
            search+=( -type d -samefile "$dir" -prune -o )
        fi
    done
    search+=( -type f '(' -iname '*.mkv' -o -iname '*.mp4'
              -o -iname '*.srt' -o -iname '*.ts' -o -iname '*.edl' -o -iname '*.mpg' ')' )
    # All real paths are absolute. Mark younger candidates so the user can
    # distinguish an age deferral from an empty source or a failed parse.
    if (( 10#$min_age_minutes > 0 )); then
        search+=( '(' -mmin "+$min_age_minutes" -print0 -o -printf 'recent:%p\0' ')' )
    else
        search+=( -print0 )
    fi
    find "${search[@]}" | LC_ALL=C sort -z
}

if [[ $dry_run == true ]]; then log 'PREVIEW ONLY. No recordings will be moved.'; fi
# lastpipe keeps the counts in this shell and pipefail reports scan errors.
shopt -s lastpipe
scan_source | while IFS= read -r -d '' recording; do
    if [[ $recording == recent:* ]]; then
        log "SKIP (too recent, min_age_minutes=$min_age_minutes) ${recording#recent:}"
        ((++skipped))
        continue
    fi
    sort_recording "$recording"
done
if [[ $autopulse_enabled == true ]] && (( ${#pulse_paths[@]} )); then
    refresh_autopulse
fi
log "Sorted: $sorted | Review: $manual | Skipped: $skipped | Errors: $errors"
(( errors == 0 ))
