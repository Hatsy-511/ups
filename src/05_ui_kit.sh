#!/usr/bin/env bash

G_TL=""
G_TR=""
G_BL=""
G_BR=""
G_H=""
G_V=""
G_TL_T=""
G_TR_T=""
UI_TITLE=""
UI_RIGHT=""
UI_HDR=()
UI_TAIL=()
UI_OUT=()
UI_TABS=0
UI_PW=40
UI_CW=36
NAV=""
_VL=0
_PL=""
_TR=""
_REP=""

ui_glyphs(){
  if [[ "${UPS_THEME_ACTIVE:-}" == "mono-classic" || -n "${UPS_ASCII:-}" ]]; then
    G_TL="+"
    G_TR="+"
    G_BL="+"
    G_BR="+"
    G_H="-"
    G_V="|"
    G_TL_T="+"
    G_TR_T="+"
  else
    G_TL="╭"
    G_TR="╮"
    G_BL="╰"
    G_BR="╯"
    G_H="─"
    G_V="│"
    G_TL_T="├"
    G_TR_T="┤"
  fi
}

ui_metrics(){
  local c
  c=$(term_cols)
  UI_PW=$c
  (( UI_PW > 60 )) && UI_PW=60
  UI_CW=$(( UI_PW - 4 ))
}

ui_plain(){
  local s
  printf -v s '%b' "$1"
  while [[ "$s" =~ $'\e'\[[0-9\;]*[A-Za-z] ]]; do
    s="${s/"${BASH_REMATCH[0]}"/}"
  done
  _PL="$s"
}

ui_vlen(){
  ui_plain "$1"
  local LC_ALL=C.UTF-8
  _VL=${#_PL}
}

ui_trunc(){
  local s="$1" max="$2" LC_ALL=C.UTF-8
  if (( max < 2 )); then
    _TR=""
  elif (( ${#s} > max )); then
    _TR="${s:0:max-1}…"
  else
    _TR="$s"
  fi
}

ui_rep(){
  local n="$1" ch="$2"
  (( n < 0 )) && n=0
  printf -v _REP '%*s' "$n" ''
  _REP="${_REP// /$ch}"
}

ui_add(){
  local l
  printf -v l '%b' "$1"
  UI_OUT+=("$l")
}

ui_bar(){
  local pct="${1:-0}" w="${2:-6}" fill i on="" off="" col="$GREEN"
  [[ "$pct" =~ ^[0-9]+$ ]] || pct=0
  (( pct > 100 )) && pct=100
  (( pct >= 85 )) && col="$RED"
  (( pct >= 60 && pct < 85 )) && col="$YELLOW"
  fill=$(( (pct * w + 50) / 100 ))
  for ((i=0; i<w; i++)); do
    if (( i < fill )); then
      on+="▰"
    else
      off+="▱"
    fi
  done
  printf '%b%s%b%b%s%b' "$col" "$on" "$NC" "$DIM" "$off" "$NC"
}

ui_top(){
  local t="${1:-}" r="${2:-}" vt vr fill line
  if [[ -z "$t" ]]; then
    ui_rep $(( UI_PW - 2 )) "$G_H"
    ui_add "${DIM}${G_TL}${_REP}${G_TR}${NC}"
    return 0
  fi
  ui_vlen "$t"
  vt=$_VL
  if [[ -n "$r" ]]; then
    ui_vlen "$r"
    vr=$_VL
    fill=$(( UI_PW - (vt + 4) - (vr + 4) ))
  else
    fill=$(( UI_PW - vt - 5 ))
  fi
  ui_rep "$fill" "$G_H"
  line="${DIM}${G_TL}${G_H}${NC} ${BOLD}${t}${NC} ${DIM}${_REP}"
  if [[ -n "$r" ]]; then
    line+=" ${NC}${r} ${DIM}${G_H}${G_TR}${NC}"
  else
    line+="${G_TR}${NC}"
  fi
  ui_add "$line"
}

ui_sep(){
  ui_rep $(( UI_PW - 2 )) "$G_H"
  ui_add "${DIM}${G_TL_T}${_REP}${G_TR_T}${NC}"
}

ui_bottom(){
  local info="${1:-}" vi fill
  if [[ -z "$info" ]]; then
    ui_rep $(( UI_PW - 2 )) "$G_H"
    ui_add "${DIM}${G_BL}${_REP}${G_BR}${NC}"
    return 0
  fi
  ui_vlen "$info"
  vi=$_VL
  ui_rep $(( UI_PW - 1 - (vi + 4) )) "$G_H"
  ui_add "${DIM}${G_BL}${_REP}${NC} ${info} ${DIM}${G_H}${G_BR}${NC}"
}

ui_row(){
  local s="$1" pad
  ui_vlen "$s"
  pad=$(( UI_CW - _VL ))
  (( pad < 0 )) && pad=0
  ui_add "${DIM}${G_V}${NC} ${s}$(printf '%*s' "$pad" '') ${DIM}${G_V}${NC}"
}

ui_item(){
  local sel="$1" idx="$2" label="$3" spaces pad plain
  local room=$(( UI_CW - 4 - ${#idx} ))
  ui_vlen "$label"
  if (( _VL > room )); then
    ui_trunc "$_PL" "$room"
    label="$_TR"
  fi
  if (( sel )); then
    plain="❯ ${idx}  ${label}"
    ui_vlen "$plain"
    pad=$(( UI_CW - _VL ))
    (( pad < 0 )) && pad=0
    printf -v spaces '%*s' "$pad" ''
    ui_row "${SEL}${BOLD}${plain}${spaces}${NC}"
  else
    ui_row "  ${idx}  ${label}"
  fi
}
