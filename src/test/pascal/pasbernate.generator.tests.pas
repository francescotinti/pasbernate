{ The generator of the descriptors: what it writes from shelf.pas is the file in the repository
  (shelfdescriptors.pas), and those descriptors work on a real SQLite database. }
unit pasbernate.generator.tests;

interface

uses
  blaise.testing, SysUtils, StrUtils, Generics.Collections, DateUtils, IO.Files, basedb.target, basedb.connection,
  pasbernate.mapping, pasbernate.meta, pasbernate.core, pasbernate.basedb, pasbernate.generator, pasbernate.schema, pasbernate.faults, shelf, shelfdescriptors;

type
  TGeneratorTests = class(TTestCase)
  private
    FFolder: string;
    FDatabase: TOrmBasedb;
    FPublishers, FMagazines: TOrmEntityDao;
    FOwner: TPublisher;
    function Generated(const Text: string; All: Boolean): string;
    procedure NewUnitOfWork(Connection: TDbConnection);
    procedure BirthWork;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure WritesWhatIsInTheRepository;
    procedure WhatIsDescribed;
    procedure WhatIsRefused;
    procedure TheDescriptorsWork;
  end;

implementation

{ The number of the frequency called Name, -1 if there is none. }
function FrequencyNumber(const Name: string): Int;
var
  Found: TFrequency;
begin
  Result := -1;
  if TFrequency.TryFromName(Name, Found) then
    Result := Ord(Found);
end;

procedure TGeneratorTests.SetUp;
begin
  FFolder := ExcludeTrailingPathDelimiter(GetTempDir()) + '/pasbernate-gen-' + IntToStr(GetProcessID());
  ForceDirectories(FFolder);
end;

procedure TGeneratorTests.TearDown;
begin
  DeleteTree(FFolder);
end;

{ What the generator writes for one source, or «problem: …». }
function TGeneratorTests.Generated(const Text: string; All: Boolean): string;
var
  Sources: TList<TOrmSource>;
  Source: TOrmSource;
  Problem: string;
begin
  Sources := TList<TOrmSource>.Create();
  Source := TOrmSource.Create();
  Source.FileName := 'sample.pas';
  Source.Text := Text;
  Sources.Add(Source);
  if not OrmGenerateDescriptors(Sources, 'sample.orm', All, Result, Problem) then
    Result := 'problem: ' + Problem;
end;

procedure TGeneratorTests.WritesWhatIsInTheRepository;
var
  Sources: TList<TOrmSource>;
  Source: TOrmSource;
  Output, Problem: string;
begin
  Sources := TList<TOrmSource>.Create();
  Source := TOrmSource.Create();
  Source.FileName := 'shelf.pas';
  Source.Text := ReadFile('../src/test/pascal/shelf.pas');
  Sources.Add(Source);
  AssertTrue(OrmGenerateDescriptors(Sources, 'shelfdescriptors', False, Output, Problem));
  AssertEquals('', Problem);
  AssertTrue(Output = ReadFile('../src/test/pascal/shelfdescriptors.pas'));
  { a unit with a dot in its name will do too: the compiler gave wrong names of an enumeration
    there until the end of 2026, and this unit, which has a dot, asks for them }
  AssertTrue(OrmGenerateDescriptors(Sources, 'shelf.orm', False, Output, Problem));
  AssertTrue(Pos('unit shelf.orm;', Output) >= 0);
  AssertEquals('fqMonthly|fqYearly', TFrequency.NameOf(fqMonthly) + '|' + TFrequency.NameOf(fqYearly));
  AssertEquals('on sale', TMagazineState.NameOf(msOnSale));
  AssertEquals(3, FrequencyNumber('fqYearly'));
  AssertEquals(-1, FrequencyNumber('fqNever'));
end;

procedure TGeneratorTests.WhatIsDescribed;
var
  Output: string;
begin
  Output := Generated('unit sample;' + #10 + 'interface' + #10 + 'type' + #10
    + '  TItem = class;' + #10
    + '  TItemClass = class of TItem;' + #10
    + '  (* a comment with a brace } inside *)' + #10
    + '  TBase = class' + #10
    + '  private' + #10 + '    FHidden: Int;' + #10
    + '  protected' + #10 + '    Guarded: string;' + #10
    + '  public' + #10 + '    Id: Int64; // the key' + #10
    + '    procedure Mapping(Into: TOrmMapping); virtual;' + #10
    + '  end;' + #10
    + '  TItem = class(TBase)' + #10
    + '  private' + #10 + '    [Unretained] FOwner: TObject;' + #10
    + '  public' + #10
    + '    Width, Height: Int;' + #10
    + '    Seen: TInstant;' + #10
    + '    Owner: TObject;' + #10
    + '    Parts: TList<TItem>;' + #10
    + '    class function Count: Int; static;' + #10
    + '    function Area(Scale: Int = 1; const Text: string = ''a;b''): Int; virtual; abstract;' + #10
    + '    property Cells[Index: Int]: Int read GetCell; default;' + #10
    + '    property Name: string read FName write SetName;' + #10
    + '  published' + #10
    + '    property Size: Int64 read GetSize;' + #10
    + '  end;' + #10
    + '  TOther = class' + #10 + '  public' + #10 + '    Text: string;' + #10 + '  end;' + #10
    + 'implementation' + #10
    + 'type' + #10 + '  TInner = class' + #10 + '  public' + #10 + '    procedure Mapping(Into: TOrmMapping);' + #10 + '  end;' + #10
    + 'end.' + #10, False);
  AssertEquals(-1, Pos('problem', Output));
  AssertTrue(Pos('Descriptors of: TBase, TItem. *)', Output) > 0);
  { inherited members first, with their kinds; a mapping inherited counts }
  AssertTrue(Pos('constructor TItemOrm.Create;' + #10 + 'begin' + #10 + '  inherited Create();' + #10
    + '  AddProperty(''Id'', okInteger, True, True);' + #10
    + '  AddProperty(''Width'', okInteger, True, True);' + #10
    + '  AddProperty(''Height'', okInteger, True, True);' + #10
    + '  AddProperty(''Seen'', okInstant, True, True);' + #10
    + '  AddNested(''Parts'', ''TItem'', True, True, True);' + #10
    + '  AddProperty(''Name'', okText, True, True);' + #10
    + '  AddProperty(''Size'', okInteger, False, False);' + #10 + 'end;', Output) > 0);
  AssertTrue(Pos('  TItem(Entity).Mapping(Into);', Output) > 0);
  { a narrower integer is written with its type }
  AssertTrue(Pos('    Given.Width := Int(Value.IntValue);', Output) > 0);
  AssertTrue(Pos('    Given.Id := Value.IntValue;', Output) > 0);
  { nothing private, nothing after implementation, no class without a mapping }
  AssertEquals(-1, Pos('Hidden', Output));
  AssertEquals(-1, Pos('Guarded', Output));
  AssertEquals(-1, Pos('TInner', Output));
  AssertEquals(-1, Pos('TOther', Output));
  AssertEquals(-1, Pos('Cells', Output));
  AssertTrue(Pos(', sample;', Output) > 0);
  { with «all» the class without a mapping is described too, and declares nothing }
  Output := Generated('unit sample;' + #10 + 'interface' + #10 + 'type' + #10
    + '  TOther = class' + #10 + '  public' + #10 + '    Text: string;' + #10 + '  end;' + #10 + 'implementation' + #10 + 'end.', True);
  AssertTrue(Pos('procedure TOtherOrm.Declare(Entity: TObject; Into: TOrmMapping);' + #10 + 'begin' + #10 + 'end;', Output) > 0);
end;

procedure TGeneratorTests.WhatIsRefused;
begin
  AssertEquals('problem: no class to describe in the given units: a mapped class has a method «procedure Mapping(Into: TOrmMapping)»',
    Generated('unit sample;' + #10 + 'interface' + #10 + 'type' + #10 + '  TOther = class' + #10 + '  public' + #10
    + '    Text: string;' + #10 + '  end;' + #10 + 'implementation' + #10 + 'end.', False));
  AssertEquals('problem: sample.pas: not a unit (the descriptors must be able to use it)',
    Generated('program sample;' + #10 + 'begin' + #10 + 'end.', False));
  AssertEquals('problem: the class TTwice is declared twice (units sample and sample)',
    Generated('unit sample;' + #10 + 'interface' + #10 + 'type' + #10 + '  TTwice = class' + #10 + '  end;' + #10
    + '  TTwice = class' + #10 + '  end;' + #10 + 'implementation' + #10 + 'end.', True));
end;

procedure TGeneratorTests.NewUnitOfWork(Connection: TDbConnection);
begin
  FDatabase := TOrmBasedb.Create();
  FDatabase.Add('main', Connection);
  FPublishers := TOrmEntityDao.CreateFor(FDatabase, 'TPublisher');
  FMagazines := TOrmEntityDao.CreateFor(FDatabase, 'TMagazine');
end;

procedure TGeneratorTests.BirthWork;
var
  Monthly: TMagazine;
begin
  FOwner := TPublisher.Create();
  FOwner.Name := 'Einaudi';
  FOwner.Founded := MakeDate(1933, 11, 15);
  Monthly := TMagazine.Create();
  Monthly.Title := 'Linea';
  Monthly.Price := 7.5;
  Monthly.Monthly := True;
  Monthly.Issues := 12;
  FOwner.Magazines.Add(Monthly);
  Monthly := TMagazine.Create();
  Monthly.Title := 'Arco';
  Monthly.Issues := 4;
  FOwner.Magazines.Add(Monthly);
  FPublishers.Persist(FOwner);
end;

procedure TGeneratorTests.TheDescriptorsWork;
var
  Target: TDbTarget;
  Connection: TDbConnection;
  Found: TOrmPlan;
  Read: TPublisher;
  Issue, Sample: TMagazine;
  Statement: TDbStatement;
  Several: TList<TObject>;
  Names: TList<String>;
  Refusal: string;
begin
  Found := OrmPlanOf(TPublisher.Create());
  AssertEquals('id, founded, name', Found.ColumnList());
  OrmCheckLinks(Found);
  AssertEquals('id, publisher_id, title, price, monthly, state, frequency, weight_grams, issues', OrmPlanOf(TMagazine.Create()).ColumnList());
  Target := DbParseTarget('main', FFolder + '/shelf.sqlite');
  DbLoadDriver(Target.Kind);
  Connection := TDbConnection.Create('main', Target, 0, 2000);
  Connection.Exec('create table pb_publishers (id integer primary key, founded text, name text)');
  Connection.Exec('create table pb_magazines (id integer primary key, publisher_id integer, title text, price real, '
    + 'monthly integer, state text, frequency integer, weight_grams real, issues integer)');
  NewUnitOfWork(Connection);
  FDatabase.Transact('main', @BirthWork);
  AssertTrue(FOwner.Id > 0);
  Statement := Connection.Prepare('select count(*) from pb_magazines where publisher_id = :owner and issues > 0');
  Statement.BindInteger('owner', FOwner.Id);
  AssertTrue(Statement.Next());
  AssertEquals(2, Int(Statement.AsInteger(0)));
  Statement.Close();
  { another unit of work reads them back through the generated descriptors }
  NewUnitOfWork(Connection);
  Read := TPublisher(FPublishers.Require(FOwner.Id));
  AssertEquals('Einaudi', Read.Name);
  AssertEquals('E', Read.Initial);
  AssertEquals(1933, Read.Founded.Year);
  AssertEquals(2, FPublishers.LoadChildren(Read, 'Magazines'));
  AssertEquals('Arco', Read.Magazines[0].Title);
  AssertEquals(4, Read.Magazines[0].Issues);
  AssertEquals('Linea', Read.Magazines[1].Title);
  AssertTrue(Read.Magazines[1].Monthly);
  AssertTrue(Abs(Read.Magazines[1].Price - 7.5) < 0.0001);
  Issue := TMagazine.Create();
  FMagazines.Load(Read.Magazines[1].Id, Issue);
  AssertTrue(FMagazines.LoadReference(Issue, 'Publisher'));
  AssertEquals('Einaudi', Issue.Publisher.Name);
  { ---- enumerations and a converter ---- }
  { a new row has the first value of each: its name in one column, its number in the other }
  Statement := Connection.Prepare('select count(*) from pb_magazines where state = ''draft'' and frequency = 0 and weight_grams = 0');
  AssertTrue(Statement.Next());
  AssertEquals(2, Int(Statement.AsInteger(0)));
  Statement.Close();
  { changed in a managed object: one update, with the name, the number and the kilograms }
  NewUnitOfWork(Connection);
  Issue := TMagazine(FMagazines.Find(Read.Magazines[1].Id));
  Issue.State := msOnSale;
  Issue.Frequency := fqMonthly;
  Issue.WeightGrams := 250;
  AssertEquals(1, FMagazines.Flush());
  AssertEquals(0, FMagazines.Flush());
  Statement := Connection.Prepare('select count(*) from pb_magazines where state = ''on sale'' and frequency = 2 and weight_grams = 0.25');
  AssertTrue(Statement.Next());
  AssertEquals(1, Int(Statement.AsInteger(0)));
  Statement.Close();
  { read back into the types of the class }
  NewUnitOfWork(Connection);
  Issue := TMagazine(FMagazines.Find(Read.Magazines[1].Id));
  AssertTrue(Issue.State = msOnSale);
  AssertTrue(Issue.Frequency = fqMonthly);
  AssertEquals(250, Int(Issue.WeightGrams));
  { conditions and queries speak of the column: the name, the number, the kilograms }
  Several := TList<TObject>.Create();
  FMagazines.FindFiltered(TOrmExample.Create(nil).WhereText('State', ocEqual, 'on sale'), Several);
  AssertEquals(1, Several.Count);
  Several := TList<TObject>.Create();
  FMagazines.FindFiltered(TOrmExample.Create(nil).WhereInteger('Frequency', ocEqual, Ord(fqMonthly)), Several);
  AssertEquals(1, Several.Count);
  AssertEquals(1, Int(FMagazines.CreateQuery('from TMagazine m where m.State = ''on sale'' and m.Frequency = 2 and m.WeightGrams < 1').Count()));
  AssertEquals(1, Int(FMagazines.CreateQuery('from TMagazine m where m.State = :state').SetText('state', 'draft').Count()));
  { by example: an enumeration counts when it is not at its first value }
  Sample := TMagazine.Create();
  Several := TList<TObject>.Create();
  FMagazines.FindFiltered(TOrmExample.Create(Sample), Several);
  AssertEquals(2, Several.Count);
  Sample.State := msOnSale;
  Several := TList<TObject>.Create();
  FMagazines.FindFiltered(TOrmExample.Create(Sample), Several);
  AssertEquals(1, Several.Count);
  AssertEquals('Linea', TMagazine(Several[0]).Title);
  { the schema: the columns have the types of the table, not of the class }
  Names := TList<String>.Create();
  Names.Add('TMagazine');
  AssertEquals('create table pb_magazines (id integer primary key, publisher_id integer, title text, price real, monthly integer, '
    + 'state text, frequency integer, weight_grams real, issues integer)', OrmSchemaScript(Names, odSqlite)[0]);
  { NULL reads as the first value; a text that is no value is refused, with the class and the property }
  Connection.Exec('update pb_magazines set state = null, frequency = null, weight_grams = null where title = ''Arco''');
  Connection.Exec('update pb_magazines set state = ''lost'' where title = ''Linea''');
  NewUnitOfWork(Connection);
  Issue := TMagazine(FMagazines.Find(Read.Magazines[0].Id));
  AssertTrue(Issue.State = msDraft);
  AssertTrue(Issue.Frequency = fqUnknown);
  AssertEquals(0, Int(Issue.WeightGrams));
  Refusal := '';
  try
    FMagazines.Find(Read.Magazines[1].Id);
  except
    on E: EOrmMapping do
      Refusal := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('enum-unknown: TMagazine: «lost» is not a value of the property «State»', Refusal);
  Connection.Exec('update pb_magazines set state = ''CLOSED'', frequency = 9 where title = ''Linea''');
  NewUnitOfWork(Connection);
  Refusal := '';
  try
    FMagazines.Find(Read.Magazines[1].Id);
  except
    on E: EOrmMapping do
      Refusal := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('enum-unknown: TMagazine: «9» is not a value of the property «Frequency»', Refusal);
  { an "update" writes what the table has: the text or the number of the enumeration, the kilograms }
  AssertEquals(1, FMagazines.CreateQuery('update TMagazine m set m.State = ''closed'', m.Frequency = m.Frequency - 8, m.WeightGrams = 0.5 where m.Title = :title')
    .SetText('title', 'Linea').Execute());
  Issue := TMagazine(FMagazines.Find(Read.Magazines[1].Id));
  AssertTrue(Issue.State = msClosed);
  AssertTrue(Issue.Frequency = fqWeekly);
  AssertEquals(500, Int(Issue.WeightGrams));
  Connection.Close();
end;

initialization
  RegisterTest(TGeneratorTests);

end.
