(* Memory core: pure, no I/O. State is rebuilt from an append-only event log. *)

type lens = Work | Personal
type scope = Private of lens | Shared

(* [sources] are the log entries that hold this item's current or past text. *)
type item = {
  id : string; scope : scope; owner : lens; text : string; sources : int list;
}

type command =
  | Save of string                 (* text, stored in the caller's lens *)
  | Replace of string * string     (* old id, new text *)
  | Forget of string               (* id *)
  | Share of string                (* id: an explicit user action *)

type error = Not_found_ | Secret_blocked | Key_reused

type reply = (string, error) result

(* One accepted request. [lens] comes from the connection, never from text. *)
(* [scrubbed] means the text was deleted from this entry. *)
type event = {
  seq : int; lens : lens; key : string; command : command; scrubbed : bool;
}

type request = { lens : lens; key : string; command : command }

module Ids = Map.Make (String)
module Seq_map = Map.Make (Int)
module Keys = Map.Make (struct
  type t = lens * string
  let compare = compare
end)

type state = {
  items : item Ids.t;
  seen : (int * reply) Keys.t;    (* request key -> log entry, reply *)
  work_n : int;
  personal_n : int;
  shared_n : int;
  log : event Seq_map.t;
  next : int;
}

let empty =
  { items = Ids.empty; seen = Keys.empty;
    work_n = 0; personal_n = 0; shared_n = 0; log = Seq_map.empty; next = 1 }

(* ---- secret blocking ---- *)

let contains s sub =
  let n = String.length s and m = String.length sub in
  let rec go i = i + m <= n && (String.sub s i m = sub || go (i + 1)) in
  go 0

let secret_word w =
  let starts p =
    String.length w >= String.length p + 8 && String.sub w 0 (String.length p) = p
  in
  List.exists starts [ "sk-"; "ghp_"; "github_pat_"; "AKIA"; "xoxb-"; "AIza" ]

let looks_secret text =
  let low = String.lowercase_ascii text in
  let words =
    String.split_on_char ' '
      (String.map
         (function '\n' | '\t' | '"' | '\'' | '=' | ':' | ',' -> ' ' | c -> c)
         text)
  in
  List.exists secret_word words
  || List.exists (contains low) [ "password="; "password:"; "private key-----" ]

(* ---- rules ---- *)

(* The only definition of who sees what. Every read goes through it. *)
let visible lens item =
  match item.scope with Shared -> true | Private l -> l = lens

(* Ids are numbered per lens, so one lens's activity never shifts another's. *)
let fresh st lens text seq =
  let st, id =
    match lens with
    | Work -> let n = st.work_n + 1 in { st with work_n = n }, "w-" ^ string_of_int n
    | Personal ->
      let n = st.personal_n + 1 in { st with personal_n = n }, "p-" ^ string_of_int n
  in
  let item = { id; scope = Private lens; owner = lens; text; sources = [ seq ] } in
  { st with items = Ids.add id item st.items }, id

(* A caller may change only what it owns. Hidden and missing look the same. *)
let owned st lens id =
  match Ids.find_opt id st.items with
  | Some item when item.owner = lens -> Some item
  | _ -> None

let blank = function
  | Save _ -> Save ""
  | Replace (id, _) -> Replace (id, "")
  | c -> c

(* Delete the text held by these log entries. *)
let scrub st seqs =
  let log =
    List.fold_left
      (fun log n ->
         Seq_map.update n
           (Option.map (fun (e : event) ->
              { e with command = blank e.command; scrubbed = true }))
           log)
      st.log seqs
  in
  { st with log }

let run st lens seq = function
  | Save text ->
    if looks_secret text then st, Error Secret_blocked
    else let st, id = fresh st lens text seq in st, Ok id
  | Replace (old, text) ->
    (match owned st lens old with
     | None -> st, Error Not_found_
     | Some _ when looks_secret text -> st, Error Secret_blocked
     | Some item ->
       let st = scrub st item.sources in
       let items =
         Ids.add old { item with text; sources = [ seq ] } st.items
       in
       { st with items }, Ok old)
  | Forget id ->
    (match owned st lens id with
     | None -> st, Error Not_found_
     | Some item ->
       let st = scrub st item.sources in
       { st with items = Ids.remove id st.items }, Ok id)
  | Share id ->
    (match owned st lens id with
     | None -> st, Error Not_found_
     | Some ({ scope = Private _; _ } as item) ->
       (* new id, so the private numbering is not revealed *)
       let n = st.shared_n + 1 in
       let sid = "s-" ^ string_of_int n in
       let items =
         Ids.add sid { item with id = sid; scope = Shared }
           (Ids.remove id st.items)
       in
       { st with items; shared_n = n }, Ok sid
     | Some _ -> st, Ok id)

(* Is this the request that the log entry recorded? *)
let same_request (e : event) command =
  if e.scrubbed then blank e.command = blank command else e.command = command

(* [key] makes retries safe: the same request returns the first answer. *)
let apply st ({ lens; key; command } : request) =
  match Keys.find_opt (lens, key) st.seen with
  | Some (n, reply) when same_request (Seq_map.find n st.log) command -> st, reply
  | Some _ -> st, Error Key_reused
  | None ->
    let seq = st.next in
    let st', reply = run st lens seq command in
    (match reply with
     | Ok _ ->
       let e : event = { seq; lens; key; command; scrubbed = false } in
       { st' with
         seen = Keys.add (lens, key) (seq, reply) st'.seen;
         log = Seq_map.add seq e st'.log;
         next = seq + 1 },
       reply
     | Error _ -> st, reply)      (* rejected text is never logged *)

(* Apply one stored entry when loading. *)
let restore st (e : event) =
  let st, reply = apply st { lens = e.lens; key = e.key; command = e.command } in
  if Result.is_error reply then failwith "log does not replay";
  if e.scrubbed then scrub st [ e.seq ] else st

let events st = List.map snd (Seq_map.bindings st.log)
let replay es = List.fold_left restore empty es

(* ---- recall ---- *)

let words s =
  String.lowercase_ascii s
  |> String.map (function ('a' .. 'z' | '0' .. '9') as c -> c | _ -> ' ')
  |> String.split_on_char ' '
  |> List.filter (fun w -> String.length w > 2)
  |> List.sort_uniq compare

(* What a caller gets back. Internal fields such as [sources] stay inside:
   they count entries from both lenses. *)
type view = { vid : string; vtext : string; shared : bool }

(* rough estimate, not a real tokenizer *)
let tokens s = (String.length s + 3) / 4

(* Filter by lens FIRST, then score, so hidden items cannot affect ranking. *)
let recall st lens ~query ~budget =
  let q = words query in
  let score item =
    List.length (List.filter (fun w -> List.mem w q) (words item.text))
  in
  let ranked =
    Ids.bindings st.items
    |> List.map snd
    |> List.filter (visible lens)
    |> List.map (fun i -> score i, i)
    |> List.filter (fun (s, _) -> s > 0)
    |> List.stable_sort (fun (a, _) (b, _) -> compare b a)
  in
  let _, picked =
    List.fold_left
      (fun (used, acc) (_, i) ->
         let cost = tokens i.text in
         if used + cost > budget then used, acc else used + cost, i :: acc)
      (0, []) ranked
  in
  List.rev_map
    (fun i -> { vid = i.id; vtext = i.text; shared = i.scope = Shared })
    picked
