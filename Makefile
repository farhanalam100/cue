FLAGS = -I +unix unix.cmxa

test:
	ocamlopt $(FLAGS) memory.ml store.ml test.ml -o test.exe
	./test.exe

server:
	ocamlopt $(FLAGS) memory.ml store.ml server.ml -o server.exe

e2e: server
	sh e2e.sh
