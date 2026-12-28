open Memory

let checks = ref 0
let check name ok =
  incr checks;
  if not ok then (prerr_endline ("FAIL: " ^ name); exit 1)

let req lens key command : request = { lens; key; command }
let step st lens key c = apply st (req lens key c)

let unit_tests () =
  let st, a = step empty Personal "k1" (Save "my health notes") in
  let st, _ = step st Work "k2" (Save "project uses OCaml") in
  let seen l q = List.map (fun i -> i.vtext) (recall st l ~query:q ~budget:300) in
  check "work cannot recall personal" (seen Work "health notes" = []);
  check "personal recalls own" (seen Personal "health" = [ "my health notes" ]);
  let id = Result.get_ok a in
  check "work cannot forget personal"
    (snd (step st Work "k3" (Forget id)) = Error Not_found_);
  check "work cannot share personal"
    (snd (step st Work "k4" (Share id)) = Error Not_found_);
  let again, b = step st Personal "k1" (Save "my health notes") in
  check "retry gives same id" (a = b);
  check "retry adds nothing" (events again = events st);
  check "reused key rejected"
    (snd (step st Personal "k1" (Save "other")) = Error Key_reused);
  let s2, r = step st Work "k5" (Save "key sk-abcdefgh12345678") in
  check "secret blocked" (r = Error Secret_blocked);
  check "secret not logged" (events s2 = events st);
  let shared, _ = step st Personal "k6" (Share id) in
  check "shared is visible to work"
    (recall shared Work ~query:"health" ~budget:300 <> []);
  check "replay rebuilds state"
    (let r = replay (events shared) in
     Ids.bindings r.items = Ids.bindings shared.items);
  check "budget respected"
    (recall st Work ~query:"project OCaml" ~budget:1 = [])

(* ---- randomized leak test ----
   Run Work's requests with and without random Personal activity
   (no Share). Everything Work can observe must be identical. *)

let pick l = List.nth l (Random.int (List.length l))
let vocab = [ "auth"; "login"; "salary"; "doctor"; "client"; "ocaml"; "deploy" ]
let text () = pick vocab ^ " " ^ pick vocab
let any_id () = pick [ "w-"; "p-"; "s-" ] ^ string_of_int (1 + Random.int 6)
let key () = "k" ^ string_of_int (Random.int 15)

let command ~share =
  match Random.int (if share then 4 else 3) with
  | 0 -> Save (text ())
  | 1 -> Replace (any_id (), text ())
  | 2 -> Forget (any_id ())
  | _ -> Share (any_id ())

let leak_trial seed =
  Random.init seed;
  let rec go n alone mixed =
    if n = 0 then true
    else if Random.bool () then
      let p = req Personal (key ()) (command ~share:false) in
      go (n - 1) alone (fst (apply mixed p))
    else
      let w = req Work (key ()) (command ~share:true) in
      let alone, r1 = apply alone w in
      let mixed, r2 = apply mixed w in
      let q = text () in
      r1 = r2
      && recall alone Work ~query:q ~budget:20
         = recall mixed Work ~query:q ~budget:20
      && go (n - 1) alone mixed
  in
  go 60 empty empty

(* ---- storage ---- *)

let fresh_path () =
  let p = Filename.temp_file "mem" ".log" in Sys.remove p; p

let on_disk (t : Store.t) word = contains (Store.read t.path) word

let same (a : state) (b : state) =
  Ids.bindings a.items = Ids.bindings b.items
  && events a = events b
  && Keys.bindings a.seen = Keys.bindings b.seen

let storage_tests () =
  let path = fresh_path () in
  let t = Store.open_ path in
  let go lens k c = Store.apply t (req lens k c) in
  let id = Result.get_ok (go Personal "a" (Save "alpha\nsecretive")) in
  check "saved to disk" (on_disk t "alpha");
  ignore (go Personal "b" (Replace (id, "bravo")));
  check "replaced text removed" (not (on_disk t "alpha"));
  let sid = Result.get_ok (go Personal "c" (Share id)) in
  ignore (go Personal "d" (Forget sid));
  check "forgotten shared text removed" (not (on_disk t "bravo"));
  check "retry after forget does not recreate"
    (go Personal "a" (Save "alpha\nsecretive") = Ok id
     && Ids.is_empty t.state.items);
  check "reopen matches" (same (Store.open_ path).state t.state);
  ignore (go Work "e" (Save "charlie"));
  Out_channel.with_open_gen [ Open_append ] 0o600 path
    (fun oc -> output_string oc "99 W \"half");
  let r = Store.open_ path in
  check "cut-off line ignored" (same r.state t.state);
  ignore (Store.apply r (req Work "f" (Save "delta")));
  check "writes work after recovery" (same (Store.open_ path).state r.state);
  Sys.remove path

(* Unique texts: after any run, text that no item holds is not on disk. *)
let deletion_trial seed =
  Random.init seed;
  let path = fresh_path () in
  let t = Store.open_ path in
  let written = ref [] in
  for n = 1 to 40 do
    let lens = if Random.bool () then Work else Personal in
    let text = Printf.sprintf "<%d>" n in
    let command =
      match command ~share:true with
      | Save _ -> Save text
      | Replace (i, _) -> Replace (i, text)
      | c -> c
    in
    written := text :: !written;
    ignore (Store.apply t (req lens (key ()) command))
  done;
  let live = List.map (fun (_, i) -> i.text) (Ids.bindings t.state.items) in
  let ok =
    List.for_all (fun w -> on_disk t w = List.mem w live) !written
    && same (Store.open_ path).state t.state
  in
  if Sys.file_exists path then Sys.remove path;
  ok

let () =
  unit_tests ();
  storage_tests ();
  for seed = 1 to 300 do
    check ("deletion, seed " ^ string_of_int seed) (deletion_trial seed)
  done;
  for seed = 1 to 5000 do
    check ("leak, seed " ^ string_of_int seed) (leak_trial seed)
  done;
  Printf.printf "all %d checks passed\n" !checks
