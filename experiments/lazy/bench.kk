// Times each workload over the t-json API (bt) and the lazy-constructor API (bl) on the same completion list.
import std/time/timer
import std/time/duration
import std/num/ddouble
import lsp/internal/json
import lsp/protocol/internal/validate
import bt
import bl

fun time(name: string, reps: int, f: () -> <div,ndet,exn> int): <div,ndet,exn,console> ()
  fun go(i: int, acc: int): <div,ndet,exn> int
    if i <= 0 then acc else go(i - 1, acc + f())
  val (d, chk) = elapsed(fn() go(reps, 0))
  println(name.pad-right(28) ++ (d.seconds * 1000.0.ddouble / reps.ddouble).show(3) ++ " ms   (check " ++ chk.show ++ ")")

pub fun main()
  val n = 2000
  val reps = 50
  val text = bt/build(n)
  val j = parse(text)
  println("completion list: " ++ n.show ++ " items, " ++ text.count.show ++ " chars, " ++ reps.show ++ " reps")
  time("parse", reps, fn() parse(text).show.count)
  time("validate", reps, fn() if conforms(j, shape-completion-list) then 1 else 0)
  time("t-json read", reps, fn() bt/read(j))
  time("lazy read", reps, fn() bl/read(j))
  time("t-json read trusting", reps, fn() bt/read-trusting(j))
  time("t-json read labels", reps, fn() bt/read-labels(j))
  time("lazy read labels", reps, fn() bl/read-labels(j))
  time("t-json read twice", reps, fn() bt/read-twice(j))
  time("lazy read twice", reps, fn() bl/read-twice(j))
  time("t-json build+encode", reps, fn() bt/build(n).count)
  time("lazy build+encode", reps, fn() bl/build(n).count)
  time("t-json roundtrip", reps, fn() bt/roundtrip(j).count)
  time("lazy roundtrip unforced", reps, fn() bl/roundtrip(j).count)
  time("lazy roundtrip after read", reps, fn() bl/roundtrip-read(j).count)
