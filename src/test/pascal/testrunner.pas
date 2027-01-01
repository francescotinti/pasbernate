program TestRunner;

uses
  blaise.testing,
  blaise.testing.runner.text,
  pasbernate.tests,
  pasbernate.generator.tests,
  pasbernate.schema.tests;

begin
  Halt(RunAll());
end.
