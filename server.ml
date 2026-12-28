(* Small HTTP server on localhost. The token decides user and lens. *)

open Memory

let max_body = 8192
let data = "data"
let tokens_file = Filename.concat data "tokens"

let ensure_data () =
  if not (Sys.file_exists data) then Unix.mkdir data 0o700

(* ---- tokens: only a digest is stored ---- *)

let digest t = Digest.to_hex (Digest.string t)

let valid_user u =
  u <> "" && String.length u <= 32
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) u

let add_token user lens =
  if not (valid_user user) then failwith "user: use a-z, 0-9 and -";
  if lens <> "work" && lens <> "personal" then failwith "lens: work or personal";
  ensure_data ();
  let raw =
    In_channel.with_open_bin "/dev/urandom" (fun ic ->
      Option.get (In_channel.really_input_string ic 24))
  in
  let token =
    String.concat ""
      (List.init 24 (fun i -> Printf.sprintf "%02x" (Char.code raw.[i])))
  in
  Out_channel.with_open_gen [ Open_append; Open_creat ] 0o600 tokens_file
    (fun oc -> Printf.fprintf oc "%s %s %s\n" (digest token) user lens);
  print_endline token

let lookup token =
  if not (Sys.file_exists tokens_file) then None
  else
    let d = digest token in
    In_channel.with_open_text tokens_file In_channel.input_all
    |> String.split_on_char '\n'
    |> List.find_map (fun l ->
         match String.split_on_char ' ' l with
         | [ d'; user; lens ] when d' = d ->
           Some (user, if lens = "work" then Work else Personal)
         | _ -> None)

let stores : (string, Store.t) Hashtbl.t = Hashtbl.create 8

let store user =
  match Hashtbl.find_opt stores user with
  | Some s -> s
  | None ->
    let s = Store.open_ (Filename.concat data (user ^ ".log")) in
    Hashtbl.add stores user s;
    s

(* ---- JSON output ---- *)

let quote s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | c when c < ' ' -> Printf.bprintf b "\\u%04x" (Char.code c)
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

let error code msg = code, Printf.sprintf "{\"error\":%s}" (quote msg)

(* ---- routes ---- *)

let route ~meth ~path ~headers ~body =
  let header n = List.assoc_opt n headers in
  let auth =
    match header "authorization" with
    | Some v when String.starts_with ~prefix:"Bearer " v ->
      lookup (String.sub v 7 (String.length v - 7))
    | _ -> None
  in
  match auth with
  | None -> error 401 "bad token"
  | Some _ when meth <> "POST" -> error 405 "use POST"
  | Some _ when not (String.is_valid_utf_8 body) -> error 400 "not UTF-8"
  | Some (user, lens) ->
    let write command =
      match header "idempotency-key" with
      | Some key when key <> "" && String.length key <= 128 ->
        (match Store.apply (store user) { lens; key; command } with
         | Ok id -> 200, Printf.sprintf "{\"id\":%s}" (quote id)
         | Error Not_found_ -> error 404 "not found"
         | Error Secret_blocked -> error 422 "looks like a secret"
         | Error Key_reused -> error 409 "key already used")
      | _ -> error 400 "Idempotency-Key header needed"
    in
    match String.split_on_char '/' path with
    | [ ""; "save" ] when body <> "" -> write (Save body)
    | [ ""; "replace"; id ] when body <> "" -> write (Replace (id, body))
    | [ ""; "forget"; id ] -> write (Forget id)
    | [ ""; "share"; id ] -> write (Share id)
    | [ ""; "recall" ] ->
      (* the query travels in the body, so it does not end up in URL logs *)
      let item (v : view) =
        Printf.sprintf "{\"id\":%s,\"text\":%s,\"shared\":%B,\"tokens\":%d}"
          (quote v.vid) (quote v.vtext) v.shared (tokens v.vtext)
      in
      let found = recall (store user).state lens ~query:body ~budget:300 in
      200, "{\"items\":[" ^ String.concat "," (List.map item found) ^ "]}"
    | _ -> error 404 "not found"

(* ---- HTTP ---- *)

let read_request ic =
  let left = ref 8192 in            (* limit for request line and headers *)
  let line () =
    let b = Buffer.create 80 in
    let rec go () =
      match input_char ic with
      | '\n' -> String.trim (Buffer.contents b)
      | c ->
        decr left;
        if !left < 0 then failwith "headers too long";
        Buffer.add_char b c; go ()
    in
    go ()
  in
  match String.split_on_char ' ' (line ()) with
  | [ meth; path; _ ] ->
    let rec headers acc =
      let l = line () in
      if l = "" then acc
      else
        match String.index_opt l ':' with
        | None -> failwith "bad header"
        | Some i ->
          let name = String.lowercase_ascii (String.sub l 0 i) in
          let v = String.sub l (i + 1) (String.length l - i - 1) in
          headers ((name, String.trim v) :: acc)
    in
    let headers = headers [] in
    let len =
      match List.assoc_opt "content-length" headers with
      | None -> 0
      | Some v -> int_of_string v
    in
    if len < 0 || len > max_body then failwith "bad length";
    meth, path, headers, really_input_string ic len
  | _ -> failwith "bad request line"

let handle fd =
  Unix.setsockopt_float fd Unix.SO_RCVTIMEO 5.0;
  Unix.setsockopt_float fd Unix.SO_SNDTIMEO 5.0;
  let ic = Unix.in_channel_of_descr fd in
  let code, body =
    match read_request ic with
    | meth, path, headers, body ->
      (try route ~meth ~path ~headers ~body with
       | e ->
         (* after a storage error, stop: a restart repairs a cut-off line *)
         prerr_endline (Printexc.to_string e); exit 1)
    | exception _ -> error 400 "bad request"
  in
  let reply =
    Printf.sprintf
      "HTTP/1.1 %d X\r\nContent-Type: application/json\r\n\
       Content-Length: %d\r\nConnection: close\r\n\r\n%s"
      code (String.length body) body
  in
  ignore (Unix.write_substring fd reply 0 (String.length reply))

let serve port =
  ensure_data ();
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt sock Unix.SO_REUSEADDR true;
  Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, port));
  Unix.listen sock 16;
  Printf.printf "listening on http://127.0.0.1:%d\n%!" port;
  while true do
    let fd, _ = Unix.accept sock in
    (try handle fd with
     | Unix.Unix_error _ | Sys_error _ | Sys_blocked_io -> ());
    try Unix.close fd with Unix.Unix_error _ -> ()
  done

let () =
  match Array.to_list Sys.argv with
  | [ _; "add-token"; user; lens ] -> add_token user lens
  | [ _; "serve" ] -> serve 8080
  | [ _; "serve"; port ] -> serve (int_of_string port)
  | _ -> prerr_endline "usage: server.exe add-token USER work|personal | serve [PORT]"
