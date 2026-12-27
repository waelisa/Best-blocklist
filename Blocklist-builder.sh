#!/bin/bash

#############################################################################################################################
#
# Wael Isa - www.wael.name
# P2P Blocklist - Pro Edition v1.2.1
#
# ██╗    ██╗ █████╗ ███████╗██╗         ██╗███████╗ █████╗
# ██║    ██║██╔══██╗██╔════╝██║         ██║██╔════╝██╔══██╗
# ██║ █╗ ██║███████║█████╗  ██║         ██║███████╗███████║
# ██║███╗██║██╔══██║██╔══╝  ██║         ██║╚════██║██╔══██║
# ╚███╔███╔╝██║  ██║███████╗███████╗    ██║███████║██║  ██║
# ╚══╝╚══╝ ╚═╝  ╚═╝╚══════╝╚══════╝    ╚═╝╚══════╝╚═╝  ╚═╝
#
# P2P Blocklist - Pro Edition v1.2.1
#
# Improvements in v1.2.1:
#   • Banner now appears before Step 1
#   • ASCII header date is now dynamic
#   • Explicitly deletes old build files before starting new build
#
# "Keep sharing, have fun, and stay safe!" - Wael Isa
# https://github.com/waelisa/Best-blocklist
#
#############################################################################################################################

# ============================================================================
# SMART COLOR DETECTION
# ============================================================================
if [[ -t 1 ]]; then
    RED='\033[1;31m'
    GREEN='\033[1;32m'
    YELLOW='\033[1;33m'
    BLUE='\033[1;34m'
    PURPLE='\033[1;35m'
    CYAN='\033[1;36m'
    WHITE='\033[1;37m'
    NC='\033[0m'
    BOLD='\033[1m'
    DIM='\033[2m'
else
    RED='' GREEN='' YELLOW='' BLUE='' PURPLE='' CYAN='' WHITE='' NC='' BOLD='' DIM=''
fi

# ============================================================================
# CONFIGURATION & GLOBALS
# ============================================================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="${SCRIPT_DIR}/blocklist-work"
CACHE_DIR="${WORK_DIR}/cache"
FINAL_LIST_NAME="wael.list.p2p"
FINAL_LIST="${WORK_DIR}/${FINAL_LIST_NAME}"
FINAL_PLAIN="${SCRIPT_DIR}/${FINAL_LIST_NAME}"
FINAL_ZIP="${SCRIPT_DIR}/${FINAL_LIST_NAME}.zip"
TEMP_RAW="${WORK_DIR}/raw_combined.tmp"
LOG_FILE="${WORK_DIR}/blocklist-build.log"
STATS_FILE="${WORK_DIR}/build_stats.log"
TEMP_COUNT_FILE="${WORK_DIR}/.count.tmp"
DRY_RUN=false

PARALLEL_JOBS=3
SCRIPT_VERSION="1.2.1"

# Transmission paths
TRANSMISSION_PATHS=(
    "${HOME}/.config/transmission-daemon/blocklists"
    "${HOME}/.config/transmission/blocklists"
    "/var/lib/transmission-daemon/info/blocklists"
    "${HOME}/.local/share/transmission/blocklists"
)

# CORE P2P SOURCES
declare -A SOURCES=(
    ["Naunter_Mega"]="https://raw.githubusercontent.com/Naunter/BT_BlockLists/master/bt_blocklists.gz"
    ["mxdpeep_Comprehensive"]="https://raw.githubusercontent.com/mxdpeep/p2p-blocklist-creator/master/blocklist.p2p"
    ["eMule_Security"]="http://upd.emule-security.org/ipfilter.zip"
)

# ============================================================================
# UTILITY FUNCTIONS
# ============================================================================
print_step() { echo -e "${PURPLE}[STEP ${1}/6]${NC} ${2}"; }
print_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
print_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
print_error() { echo -e "${RED}[ERROR]${NC} $1"; }
print_header() {
    echo -e "${CYAN}════════════════════════════════════════════════════════════════════${NC}"
    echo -e "${GREEN}  $1${NC}"
    echo -e "${CYAN}════════════════════════════════════════════════════════════════════${NC}"
}

format_number() { echo "$1" | sed ':a;s/\B[0-9]\{3\}\>/,&/;ta'; }

log_message() {
    mkdir -p "$(dirname "$LOG_FILE")"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

detect_distro() {
    if [ -f /etc/os-release ]; then . /etc/os-release; echo "$ID"
    elif [ -f /etc/debian_version ]; then echo "debian"
    else echo "unknown"; fi
}

# Cleanup on exit/interrupt
cleanup() {
    local exit_code=$?
    if [[ $exit_code -ne 0 ]]; then
        print_error "Script interrupted or failed (Code: $exit_code). Cleaning up..."
    fi
    [[ "$DRY_RUN" == "false" ]] && rm -rf "$WORK_DIR" 2>/dev/null
    exit $exit_code
}
trap cleanup EXIT INT TERM

# ============================================================================
# CORE ENGINES
# ============================================================================

check_dependencies() {
    print_step "1" "Checking dependencies..."
    local missing_deps=()
    for cmd in file curl gunzip awk unzip; do
        command -v $cmd &>/dev/null || missing_deps+=("$cmd")
    done

    if [ ${#missing_deps[@]} -gt 0 ]; then
        print_error "Missing: ${missing_deps[*]}"
        exit 1
    fi
    print_success "All dependencies ready"
}

find_transmission_dir() {
    print_step "2" "Detecting Transmission directory..."
    for dir in "${TRANSMISSION_PATHS[@]}"; do
        if [ -d "$dir" ]; then
            TRANSMISSION_BLOCKLIST_DIR="$dir"
            print_success "Found: $dir"
            return
        fi
    done
    TRANSMISSION_BLOCKLIST_DIR="$SCRIPT_DIR"
    print_warning "Using local directory: $SCRIPT_DIR"
    [[ "$DRY_RUN" == "false" ]] && mkdir -p "$TRANSMISSION_BLOCKLIST_DIR"
}

download_source_single() {
    local name="$1"
    local url="$2"
    local output_file="$3"
    if curl -fsSL --connect-timeout 15 --max-time 60 --retry 3 "$url" -o "$output_file"; then
        if LC_ALL=C file "$output_file" | grep -q "gzip compressed"; then
            gunzip -c "$output_file" > "${output_file}.tmp" && mv "${output_file}.tmp" "$output_file"
        elif LC_ALL=C file "$output_file" | grep -q "Zip archive"; then
            unzip -p "$output_file" > "${output_file}.tmp" && mv "${output_file}.tmp" "$output_file"
        fi
        return 0
    fi
    return 1
}

download_sources() {
    print_step "3" "Downloading core P2P sources (Parallel Mode)..."
    mkdir -p "$CACHE_DIR"
    > "$TEMP_RAW"

    local pids=()
    local count=0

    for name in "${!SOURCES[@]}"; do
        local url="${SOURCES[$name]}"
        local cache_file="${CACHE_DIR}/${name//[^A-Za-z0-9_.-]/_}.dat"
        ( download_source_single "$name" "$url" "$cache_file" ) &
        pids+=($!)
        ((count++))
    done

    local failed=0
    for pid in "${pids[@]}"; do
        if ! wait "$pid"; then ((failed++)); fi
    done

    for f in "$CACHE_DIR"/*.dat; do
        [ -e "$f" ] && cat "$f" >> "$TEMP_RAW"
    done

    if [ $failed -eq 0 ]; then
        print_success "All $count sources downloaded successfully."
    else
        print_warning "$failed sources failed to download."
    fi

    [[ ! -s "$TEMP_RAW" ]] && { print_error "No data collected. Exiting."; exit 1; }
}

clean_and_merge() {
    local input_file="$1"
    local output_file="$2"
    local stats_file="$3"

    print_info "Processing and merging IP ranges..."
    local temp_processed="${WORK_DIR}/processed.tmp"

    awk '
    function ip2dec(ip) {
        split(ip, a, ".")
        return (a[1] * 16777216) + (a[2] * 65536) + (a[3] * 256) + a[4]
    }
    {
        name = "Wael_P2P"; content = $0
        if ($0 ~ /^[A-Za-z0-9_]+:/) { split($0, parts, ":"); name = parts[1]; content = parts[2] }
        if (match(content, /[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+-[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/)) {
            split(substr(content, RSTART, RLENGTH), ips, "-")
            start = ip2dec(ips[1]); end = ip2dec(ips[2])
            if (start <= end) print name "," start "," end
        }
        else if (match(content, /[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+/)) {
            split(substr(content, RSTART, RLENGTH), parts, "/")
            start = ip2dec(parts[1]); end = start + (2^(32-parts[2])) - 1
            print name "," start "," end
        }
    }' "$input_file" | sort -t',' -k1,1 -k2,2n > "$temp_processed"

    local range_count=$(wc -l < "$temp_processed")

    awk -F',' '
    function dec2ip(d) { return sprintf("%d.%d.%d.%d", d/16777216%256, d/65536%256, d/256%256, d%256) }
    NR==1 { n=$1; s=$2; e=$3; next }
    $1==n && $2<=e+1 { if($3>e) e=$3; next }
    { printf "%s:%s-%s\n", n, dec2ip(s), dec2ip(e); n=$1; s=$2; e=$3 }
    END { if(NR>0) printf "%s:%s-%s\n", n, dec2ip(s), dec2ip(e) }' "$temp_processed" | sort -u > "$output_file"

    local final_count=$(wc -l < "$output_file")
    local savings=$((range_count - final_count))
    local efficiency=$((range_count > 0 ? (savings * 100 / range_count) : 0))

    cat > "$stats_file" << EOF
Raw ranges extracted: $range_count
Final merged ranges: $final_count
Reduction: $savings entries ($efficiency%)
Unique source names: $(awk -F':' '{print $1}' "$output_file" | sort -u | wc -l)
EOF

    echo "$final_count" > "$TEMP_COUNT_FILE"
    rm -f "$temp_processed"
    print_success "Cleaned: $(format_number $final_count) entries ($efficiency% reduction)"
}

create_header() {
    local target_file="$1"
    local count="$2"
    local raw_count=$(grep "Raw ranges extracted:" "$STATS_FILE" | cut -d' ' -f4 || echo "0")
    local eff=$(grep "Reduction:" "$STATS_FILE" | cut -d'(' -f2 | cut -d')' -f1 || echo "0%")

    cat > "$target_file" << EOF
#############################################################################################################################
#
# Wael Isa - www.wael.name
# P2P Blocklist - Pro Edition v$SCRIPT_VERSION
# Build Date: $(date '+%Y-%m-%d %H:%M:%S')
# Total Entries: $(format_number "$count")
#
# Statistics:
#   • Raw entries processed: $(format_number "${raw_count:-0}")
#   • Final entries: $(format_number "$count")
#   • Reduction: $eff
#
# "Keep sharing, have fun, and stay safe!" - Wael Isa
# https://github.com/waelisa/Best-blocklist
#
#############################################################################################################################
EOF
}

# ============================================================================
# MAIN BUILD LOGIC
# ============================================================================

build_blocklist() {
    local start_time=$(date +%s)
    print_header "🚀 P2P Blocklist Builder v$SCRIPT_VERSION"
    [[ "$DRY_RUN" == "true" ]] && print_warning "--- DRY RUN MODE: NO FILES WILL BE DEPLOYED ---"

    find_transmission_dir
    
    if [ "$DRY_RUN" == "false" ]; then
        print_info "Cleaning old build files..."
        rm -f "$FINAL_LIST" "$FINAL_PLAIN" "$FINAL_ZIP" 2>/dev/null
        mkdir -p "$WORK_DIR" "$CACHE_DIR"
    fi

    download_sources

    print_step "4" "Processing raw data..."
    local raw_lines=$(wc -l < "$TEMP_RAW")
    print_info "Raw lines in temp: $(format_number $raw_lines)"

    print_step "5" "Cleaning and merging ranges..."
    local temp_clean="${WORK_DIR}/cleaned.tmp"
    clean_and_merge "$TEMP_RAW" "$temp_clean" "$STATS_FILE"
    local cleaned_count=$(cat "$TEMP_COUNT_FILE")

    print_step "6" "Creating final blocklist..."
    if [ "$DRY_RUN" == "false" ]; then
        > "$FINAL_LIST"
        create_header "$FINAL_LIST" "$cleaned_count"
        cat "$temp_clean" >> "$FINAL_LIST"

        cp "$FINAL_LIST" "$FINAL_PLAIN"
        
        local trans_target="${TRANSMISSION_BLOCKLIST_DIR}/${FINAL_LIST_NAME}"
        cp "$FINAL_LIST" "${trans_target}.tmp" 2>/dev/null && mv "${trans_target}.tmp" "$trans_target" 2>/dev/null
        
        if command -v zip &>/dev/null; then
            (cd "$WORK_DIR" && zip -q "$FINAL_ZIP" "$FINAL_LIST_NAME")
        fi
        
        if command -v transmission-remote &>/dev/null && transmission-remote -si &>/dev/null; then
            transmission-remote --blocklist-update &>/dev/null && print_success "Transmission updated"
        fi
        
        print_success "Build complete! Saved to: $FINAL_PLAIN"
    else
        print_success "[DRY RUN] Would have created a blocklist with $cleaned_count entries."
    fi

    local elapsed=$(($(date +%s) - start_time))
    if [ -f "$STATS_FILE" ]; then
        echo ""
        print_header "📊 Build Statistics"
        while IFS= read -r line; do echo "  $line"; done < "$STATS_FILE"
        echo "  • Total Build Time: ${elapsed}s"
    fi
}

show_help() {
    echo "USAGE: $0 [OPTIONS]"
    echo ""
    echo "OPTIONS:"
    echo "  -h, --help      Show this help"
    echo "  -v, --version   Show version"
    echo "  -c, --clean     Clean work directory"
    echo "  --dry-run       Simulate build without deploying files"
    echo "  --stats         Show last build statistics"
    echo ""
}

# ============================================================================
# ENTRY POINT
# ============================================================================

print_banner() {
    echo -e "${CYAN}"
    # Note: Removed quotes from EOF to allow $(date) to expand inside the banner
    cat << EOF
██╗    ██╗ █████╗ ███████╗██╗         ██╗███████╗ █████╗
██║    ██║██╔══██╗██╔════╝██║         ██║██╔════╝██╔══██╗
██║ █╗ ██║███████║█████╗  ██║         ██║███████╗███████║
██║███╗██║██╔══██║██╔══╝  ██║         ██║╚════██║██╔══██║
╚███╔███╔╝██║  ██║███████╗███████╗    ██║███████║██║  ██║
 ╚══╝╚══╝ ╚═╝  ╚═╝╚══════╝╚══════╝    ╚═╝╚══════╝╚═╝  ╚═╝
EOF
    echo -e "${GREEN}         P2P Blocklist v$SCRIPT_VERSION - Pro Edition${NC}"
    echo -e "${CYAN}════════════════════════════════════════════════════════════════════${NC}"
    echo -e "${DIM}  Build Date: $(date '+%Y-%m-%d')${NC}\n"
}

main() {
    # 1. SHOW BANNER FIRST
    print_banner

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help) show_help; exit 0 ;;
            -v|--version) echo "v$SCRIPT_VERSION"; exit 0 ;;
            -c|--clean) rm -rf "$WORK_DIR"; echo "Cleaned $WORK_DIR"; exit 0 ;;
            --dry-run) DRY_RUN=true; shift ;;
            --stats) 
                [ -f "$STATS_FILE" ] && cat "$STATS_FILE" || echo "No stats found."
                exit 0 ;;
            *) echo "Unknown: $1"; show_help; exit 1 ;;
        esac
        shift
    done

    # 2. START STEPS
    check_dependencies
    build_blocklist
}

main "$@"
