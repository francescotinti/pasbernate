{ The generator of the descriptors: what it writes from shelf.pas is the file in the repository
  (shelf.orm.pas), and those descriptors work on a real SQLite database. }
unit pasbernate.generator.tests;

interface

uses
  blaise.testing, SysUtils, StrUtils, Generics.Collections, DateUtils, IO.Files, basedb.target, basedb.connection,
  pasbernate.mapping, pasbernate.meta, pasbernate.core, pasbernate.basedb, pasbernate.generator, shelf, shelf.orm;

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
  AssertTrue(OrmGenerateDescriptors(Sources, 'shelf.orm', False, Output, Problem));
  AssertEquals('', Problem);
  AssertTrue(Output = ReadFile('../src/test/pascal/shelf.orm.pas'));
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
  Issue: TMagazine;
  Statement: TDbStatement;
begin
  Found := OrmPlanOf(TPublisher.Create());
  AssertEquals('id, founded, name', Found.ColumnList());
  OrmCheckLinks(Found);
  AssertEquals('id, publisher_id, title, price, monthly, issues', OrmPlanOf(TMagazine.Create()).ColumnList());
  Target := DbParseTarget('main', FFolder + '/shelf.sqlite');
  DbLoadDriver(Target.Kind);
  Connection := TDbConnection.Create('main', Target, 0, 2000);
  Connection.Exec('create table pb_publishers (id integer primary key, founded text, name text)');
  Connection.Exec('create table pb_magazines (id integer primary key, publisher_id integer, title text, price real, '
    + 'monthly integer, issues integer)');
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
  Connection.Close();
end;

initialization
  RegisterTest(TGeneratorTests);

end.
