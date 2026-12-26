program TestRunner;

uses
  blaise.testing,
  blaise.testing.runner.text,
  pasbernate.tests;

begin
  Halt(RunAll());
end.
