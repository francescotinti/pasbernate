{ Writes the unit that describes the mapped classes of a program to pasbernate (see
  pasbernate.generator):

      pasbernate-descriptors --unit=NAME --output=FILE [--all] unit1.pas [unit2.pas ...]

  A mapped class is one with a method «procedure Mapping(Into: TOrmMapping)»; with --all every class
  of the given units is described. Run it before compiling, at every build. It exits with 1, and
  the reason on the error output, if there is nothing to describe. }
program descriptors;

uses
  SysUtils, StrUtils, Generics.Collections, pasbernate.generator;

function c_open(Path: Pointer; Flags, Mode: Int32): Int32; external name 'open';
function c_write(Descriptor: Int32; Data: Pointer; Count: Int): Int; external name 'write';
function c_close(Descriptor: Int32): Int32; external name 'close';

procedure Stop(const Message: string);
begin
  WriteLn(StdErr, 'pasbernate-descriptors: ' + Message);
  Halt(1);
end;

var
  Sources: TList<TOrmSource>;
  Source: TOrmSource;
  Index, Written: Int;
  Argument, UnitName, Target, Output, Problem, Path: string;
  Descriptor: Int32;
  All: Boolean;
begin
  Sources := TList<TOrmSource>.Create();
  UnitName := '';
  Target := '';
  All := False;
  for Index := 1 to ParamCount() do
  begin
    Argument := ParamStr(Index);
    if StartsStr('--unit=', Argument) then
      UnitName := Copy(Argument, 7, Length(Argument) - 7)
    else if StartsStr('--output=', Argument) then
      Target := Copy(Argument, 9, Length(Argument) - 9)
    else if Argument = '--all' then
      All := True
    else if StartsStr('--', Argument) then
      Stop('unknown option: ' + Argument)
    else
    begin
      Source := TOrmSource.Create();
      Source.FileName := Argument;
      Source.Text := ReadFile(Argument);
      if Source.Text = '' then
        Stop(Argument + ' cannot be read or is empty');
      Sources.Add(Source);
    end;
  end;
  if (UnitName = '') or (Target = '') or (Sources.Count = 0) then
    Stop('usage: pasbernate-descriptors --unit=NAME --output=FILE [--all] unit1.pas [unit2.pas ...]');
  if not OrmGenerateDescriptors(Sources, UnitName, All, Output, Problem) then
    Stop(Problem);
  { 577 = O_WRONLY, O_CREAT, O_TRUNC; 420 = rw-r--r-- }
  Path := Target + #0;
  Descriptor := c_open(Pointer(Path), 577, 420);
  if Descriptor < 0 then
    Stop('cannot write ' + Target);
  Written := c_write(Descriptor, Pointer(Output), Length(Output));
  c_close(Descriptor);
  if Written <> Length(Output) then
    Stop('writing ' + Target + ' failed');
end.
