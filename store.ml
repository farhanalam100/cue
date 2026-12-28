(* Disk storage for one process. One log entry per line. *)

open Memory

type t = { path : string; mutable state : state }

let line (e : event) =
  let lens = match e.lens with Work -> "W" | Personal -> "P" in
  let op, id, text =
    match e.command with
    | Save t -> "save", "", t
    | Replace (i, t) -> "replace", i, t
    | Forget i -> "forget", i, ""
    | Share i -> "share", i, ""
  in
  Printf.sprintf "%d %s %S %s %S %S %B\n" e.seq lens e.key op id text e.scrubbed

let parse s : event =
  Scanf.sscanf s "%d %s %S %s %S %S %B%!"
    (fun seq lens key op id text scrubbed ->
       let lens =
         match lens with "W" -> Work | "P" -> Personal | _ -> failwith "bad lens"
       in
       let command =
         match op with
         | "save" -> Save text
         | "replace" -> Replace (id, text)
         | "forget" -> Forget id
         | "share" -> Share id
         | _ -> failwith "bad command"
       in
       { seq; lens; key; command; scrubbed })

let write_all fd s =
  ignore (Unix.write_substring fd s 0 (String.length s));
  Unix.fsync fd

let with_file path flags f =
  let fd = Unix.openfile path flags 0o600 in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> f fd)

(* Write a new file, then swap it in, so a crash leaves old or new, not half. *)
let rewrite path events =
  let tmp = path ^ ".tmp" in
  with_file tmp Unix.[ O_WRONLY; O_CREAT; O_TRUNC ] (fun fd ->
    write_all fd (String.concat "" (List.map line events)));
  Unix.rename tmp path;
  with_file (Filename.dirname path) [ Unix.O_RDONLY ] Unix.fsync

let read path =
  if Sys.file_exists path then
    In_channel.with_open_bin path In_channel.input_all
  else ""

let open_ path =
  (* a leftover temp file may hold text that was meant to be deleted *)
  if Sys.file_exists (path ^ ".tmp") then Sys.remove (path ^ ".tmp");
  let parts = String.split_on_char '\n' (read path) in
  (* the last part is empty, or a line cut off by a crash *)
  let rec complete = function [] | [ _ ] -> [] | x :: r -> x :: complete r in
  let events = List.map parse (complete parts) in
  if List.nth parts (List.length parts - 1) <> "" then rewrite path events;
  { path; state = replay events }

(* Memory changes only after the disk write succeeds. *)
let apply t (r : request) =
  let next, reply = Memory.apply t.state r in
  if next.next <> t.state.next then begin
    let removes_text =
      match r.command with Replace _ | Forget _ -> true | Save _ | Share _ -> false
    in
    if removes_text then rewrite t.path (events next)
    else
      with_file t.path Unix.[ O_WRONLY; O_CREAT; O_APPEND ] (fun fd ->
        write_all fd (line (Seq_map.find t.state.next next.log)));
    t.state <- next
  end;
  reply
