{ Lengths and constraints in the mapping, in the schema written from the classes, and in what real
  databases refuse once their tables are made from it. SQLite in a temporary folder; with
  PASBERNATE_TEST_PG, PASBERNATE_TEST_MYSQL (MariaDB) and PASBERNATE_TEST_MYSQL8 (MySQL) the same
  on real servers, which are dirtied with tables whose names start with ps_. }
unit pasbernate.schema.tests;

interface

uses
  blaise.testing, SysUtils, StrUtils, Generics.Collections, DateUtils, IO.Files, basedb.target, basedb.connection,
  pasbernate.faults, pasbernate.mapping, pasbernate.meta, pasbernate.core, pasbernate.basedb, pasbernate.schema,
  school, schooldescriptors;

type
  TSchemaTests = class(TTestCase)
  private
    FFolder: string;
    FConnection: TDbConnection;
    FDatabase: TOrmBasedb;
    FDialect: TOrmDialect;
    function Classes: TList<String>;
    function Statement(const Starts: string; Among: TList<String>): string;
    function MappingFault(const TypeName: string): string;
    procedure Run(const Sql: string);
    function Refusal(const Sql: string): string;
    function Number(const Sql: string): Int64;
    procedure DropTables;
    procedure NewUnitOfWork;
    procedure Constraints(const Address: string);
    procedure TheSession;
    function Teachers(Session: TOrmSession): string;
    procedure BulkChanges;
    procedure PathsOfManySteps;
    function ReadOnlyFault(Session: TOrmSession): string;
    procedure TheDraft;
    procedure OnServer(const Variable: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheScript;
    procedure TheOrderOfTheTables;
    procedure TwoClassesOnOneTable;
    procedure WhatTheProgramDeclares;
    procedure WhatIsRefused;
    procedure ConstraintsOnSqlite;
    procedure ConstraintsOnPostgres;
    procedure ConstraintsOnMariaDb;
    procedure ConstraintsOnMysql;
  end;

implementation

procedure TSchemaTests.SetUp;
begin
  FFolder := ExcludeTrailingPathDelimiter(GetTempDir()) + '/pasbernate-schema-' + IntToStr(GetProcessID());
  ForceDirectories(FFolder);
  FConnection := nil;
  OrmResetMappings();
end;

procedure TSchemaTests.TearDown;
begin
  OrmResetMappings();
  if FConnection <> nil then
    FConnection.Close();
  DeleteTree(FFolder);
end;

function TSchemaTests.Classes: TList<String>;
begin
  Result := TList<String>.Create();
  Result.Add('TSchool');
  Result.Add('TTeacher');
  Result.Add('TCourse');
  Result.Add('TSubject');
end;

{ The only statement that starts that way, '' if there is none or more than one. }
function TSchemaTests.Statement(const Starts: string; Among: TList<String>): string;
var
  Index, Count: Int;
begin
  Result := '';
  Count := 0;
  for Index := 0 to Among.Count - 1 do
    if Pos(Starts, Among[Index]) = 0 then
    begin
      Result := Among[Index];
      Count := Count + 1;
    end;
  if Count <> 1 then
    Result := '';
end;

procedure TSchemaTests.TheScript;
var
  Script: TList<String>;
begin
  Script := OrmSchemaScript(Classes(), odSqlite);
  { five tables, and an index for each column of a link but the first of the table in the middle }
  AssertEquals(10, Script.Count);
  { the one pointed to first; on SQLite a circle needs nothing else }
  AssertEquals('create table ps_subjects (code varchar(12) primary key not null, title text)', Script[0]);
  AssertEquals('create table ps_courses (id integer primary key, subject_code varchar(12), level varchar(10), open varchar(1), '
    + 'starts text not null, constraint fk_ps_courses_subject_code foreign key (subject_code) references ps_subjects (code))', Script[1]);
  AssertEquals('create table ps_schools (id integer primary key, name varchar(60) not null unique, code text unique, rector_id integer, '
    + 'constraint fk_ps_schools_rector_id foreign key (rector_id) references ps_teachers (id))', Script[2]);
  AssertEquals('create table ps_teachers (id integer primary key, name varchar(80), school_id integer not null, mentor_id integer, '
    + 'constraint fk_ps_teachers_school_id foreign key (school_id) references ps_schools (id), '
    + 'constraint fk_ps_teachers_mentor_id foreign key (mentor_id) references ps_teachers (id))', Script[3]);
  AssertEquals('create table ps_course_teachers (course_id integer not null, teacher_id integer not null, primary key (course_id, teacher_id), '
    + 'constraint fk_ps_course_teachers_course_id foreign key (course_id) references ps_courses (id), '
    + 'constraint fk_ps_course_teachers_teacher_id foreign key (teacher_id) references ps_teachers (id))', Script[4]);
  Script := OrmSchemaScript(Classes(), odPostgres);
  AssertEquals('create table ps_courses (id bigserial primary key, subject_code varchar(12), level varchar(10), open varchar(1), '
    + 'starts date not null, constraint fk_ps_courses_subject_code foreign key (subject_code) references ps_subjects (code))', Script[1]);
  { a circle: the first table without the foreign key, which comes after the tables }
  AssertEquals('create table ps_schools (id bigserial primary key, name varchar(60) not null unique, code text unique, rector_id bigint)', Script[2]);
  AssertEquals('alter table ps_schools add constraint fk_ps_schools_rector_id foreign key (rector_id) references ps_teachers (id)', Script[5]);
  Script := OrmSchemaScript(Classes(), odMysql);
  AssertEquals('create table ps_subjects (code varchar(12) primary key not null, title text) default charset=utf8mb4', Script[0]);
  AssertEquals('create table ps_schools (id bigint auto_increment primary key, name varchar(60) not null unique, '
    + 'code varchar(190) unique, rector_id bigint) default charset=utf8mb4', Script[2]);
  AssertEquals('create table ps_course_teachers (course_id bigint not null, teacher_id bigint not null, primary key (course_id, teacher_id), '
    + 'constraint fk_ps_course_teachers_course_id foreign key (course_id) references ps_courses (id), '
    + 'constraint fk_ps_course_teachers_teacher_id foreign key (teacher_id) references ps_teachers (id)) default charset=utf8mb4', Script[4]);
  AssertEquals('alter table ps_schools add constraint fk_ps_schools_rector_id foreign key (rector_id) references ps_teachers (id)', Script[5]);
end;

procedure TSchemaTests.TheOrderOfTheTables;
var
  Names, Script: TList<String>;
begin
  { the foreign key is declared by the list: nothing of it if the table of the items is not asked for }
  Names := TList<String>.Create();
  Names.Add('TSubject');
  Script := OrmSchemaScript(Names, odPostgres);
  AssertEquals(1, Script.Count);
  { a class left out: its table must be there, the foreign key is written all the same }
  Names := TList<String>.Create();
  Names.Add('TSchool');
  Script := OrmSchemaScript(Names, odPostgres);
  AssertEquals(2, Script.Count);
  AssertEquals('create table ps_schools (id bigserial primary key, name varchar(60) not null unique, code text unique, rector_id bigint, '
    + 'constraint fk_ps_schools_rector_id foreign key (rector_id) references ps_teachers (id))', Script[0]);
  { the same foreign key from the two sides of the link is written once }
  OrmDeclareMapping('TCourse').ForeignKey('Subject');
  Script := OrmSchemaScript(Classes(), odSqlite);
  AssertEquals('create table ps_courses (id integer primary key, subject_code varchar(12), level varchar(10), open varchar(1), '
    + 'starts text not null, constraint fk_ps_courses_subject_code foreign key (subject_code) references ps_subjects (code))', Script[1]);
  { a unique link (one to one) has the index of the constraint, and no other }
  OrmDeclareMapping('TSchool').Unique('RectorId');
  Script := OrmSchemaScript(Classes(), odSqlite);
  AssertEquals(9, Script.Count);
  AssertEquals('', Statement('create index ix_ps_schools_rector_id', Script));
end;

procedure TSchemaTests.TwoClassesOnOneTable;
var
  Names: TList<String>;
  Message: string;
begin
  Names := TList<String>.Create();
  Names.Add('TSchoolName');
  Names.Add('TSchool');
  { who says nothing follows who says something, in whatever order they come }
  AssertEquals('create table ps_schools (id bigserial primary key, name varchar(60) not null unique, code text unique, rector_id bigint, '
    + 'constraint fk_ps_schools_rector_id foreign key (rector_id) references ps_teachers (id))', OrmSchemaScript(Names, odPostgres)[0]);
  { two lengths }
  OrmDeclareMapping('TSchoolName').Length('Name', 70);
  Message := '';
  try
    OrmSchemaScript(Names, odPostgres);
  except
    on E: EOrmMapping do
      Message := E.Fault + ': ' + E.Message;
  end;
  AssertEquals('schema-two-types: schema: the column name of the table ps_schools is varchar(70) for one class and varchar(60) for another', Message);
end;

{ The mapping the program declares adds to the one of the class, and wins property by property. }
procedure TSchemaTests.WhatTheProgramDeclares;
var
  Declared: TOrmMapping;
  Names: TList<String>;
begin
  Names := TList<String>.Create();
  Names.Add('TTeacher');
  Declared := OrmDeclareMapping('TTeacher');
  Declared.Length('NAME', 20);
  Declared.Length('name', 30);
  Declared.NotNull('Name');
  Declared.Unique('Name');
  { a link declared again starts over }
  Declared.Reference('Mentor', 'MentorId');
  AssertEquals('create table ps_teachers (id integer primary key, name varchar(30) not null unique, school_id integer not null, mentor_id integer, '
    + 'constraint fk_ps_teachers_school_id foreign key (school_id) references ps_schools (id))', OrmSchemaScript(Names, odSqlite)[0]);
  { with OnlyListed, a property that has a length or a constraint is a listed one }
  Declared := OrmDeclareMapping('TCourse');
  Declared.OnlyListed();
  Names := TList<String>.Create();
  Names.Add('TCourse');
  Declared.Column('SubjectCode');
  AssertEquals('create table ps_courses (id integer primary key, subject_code varchar(12), level varchar(10), open varchar(1), starts text not null)',
    OrmSchemaScript(Names, odSqlite)[0]);
end;

{ 'fault|parts|message' of the mapping of a class as it is declared now; the program's mappings are forgotten. }
function TSchemaTests.MappingFault(const TypeName: string): string;
var
  Index: Int;
begin
  Result := '';
  try
    OrmCheckLinks(OrmPlanOf(OrmClassNamed(TypeName).NewObject()));
  except
    on E: EOrmMapping do
    begin
      Result := E.Fault;
      for Index := 0 to E.Parts.Count - 1 do
        Result := Result + '|' + E.Parts[Index];
      Result := Result + '|' + E.Message;
    end;
  end;
  OrmResetMappings();
end;

procedure TSchemaTests.WhatIsRefused;
begin
  AssertEquals('', MappingFault('TSchool'));
  OrmDeclareMapping('TSchool').Length('RectorId', 10);
  AssertEquals('length-not-text|TSchool|RectorId|TSchool: the property «RectorId» has a length, but its column is not a text', MappingFault('TSchool'));
  OrmDeclareMapping('TSchool').Length('Name', 0);
  AssertEquals('length-too-short|TSchool|Name|0|TSchool: the length of the property «Name» must be at least 1 (it is 0)', MappingFault('TSchool'));
  OrmDeclareMapping('TSchool').NotNull('Street');
  AssertEquals('no-such-property|TSchool|Street|TSchool: the class has no property «Street» to store', MappingFault('TSchool'));
  OrmDeclareMapping('TSubject').Formula('Title', 'upper({alias}.code)');
  AssertEquals('', MappingFault('TSubject'));
  OrmDeclareMapping('TSchool').Formula('Name', 'upper({alias}.code)');
  AssertEquals('constraint-computed|TSchool|Name|TSchool: «Name» is computed (Formula): it has no column for a length, «not null» or «unique»',
    MappingFault('TSchool'));
  OrmDeclareMapping('TSchool').ForeignKey('RectorId');
  AssertEquals('foreign-key-not-link|TSchool|RectorId|TSchool: foreign key: «RectorId» is not a link declared with Reference, Children or ManyToMany',
    MappingFault('TSchool'));
  OrmDeclareMapping('TSchool').Database('other');
  AssertEquals('foreign-key-database|TSchool|Rector|other|TTeacher|main|'
    + 'TSchool.Rector: a foreign key does not leave its database: TSchool is in «other», TTeacher in «main»', MappingFault('TSchool'));
  { the same from a list, and through a table in the middle }
  OrmDeclareMapping('TSubject').Database('other');
  AssertEquals(0, Pos('foreign-key-database|TSubject|Courses|', MappingFault('TSubject')));
  OrmDeclareMapping('TCourse').Database('other');
  AssertEquals(0, Pos('foreign-key-database|TCourse|Teachers|', MappingFault('TCourse')));
  { a property left out takes its constraints with it }
  OrmDeclareMapping('TSchool').Skip('Name');
  AssertEquals('', MappingFault('TSchool'));
end;

procedure TSchemaTests.Run(const Sql: string);
begin
  FConnection.Exec(Sql);
end;

{ Why the database refuses a statement: 'duplicate', 'null', 'link', 'length', what it said for anything else, '' if it takes it. }
function TSchemaTests.Refusal(const Sql: string): string;
var
  Lower: string;
begin
  Result := '';
  try
    FConnection.Exec(Sql);
  except
    on E: Exception do
    begin
      Lower := LowerCase(E.Message);
      if OrmIsDuplicateKey(E.Message) then
        Result := 'duplicate'
      else if Pos('foreign key', Lower) >= 0 then
        Result := 'link'
      else if (Pos('too long', Lower) >= 0) then
        Result := 'length'
      else if (Pos('not null', Lower) >= 0) or (Pos('not-null', Lower) >= 0) or (Pos('cannot be null', Lower) >= 0) then
        Result := 'null'
      else
        Result := E.Message;
    end;
  end;
end;

function TSchemaTests.Number(const Sql: string): Int64;
var
  Asked: TDbStatement;
begin
  Result := -1;
  Asked := FConnection.Prepare(Sql);
  if Asked.Next() then
    Result := Asked.AsInteger(0);
  Asked.Close();
end;

{ Tables that point to each other: on MySQL and SQLite they go only with the checks off. }
procedure TSchemaTests.DropTables;
var
  Names: TList<String>;
  Index: Int;
begin
  Names := TList<String>.Create();
  Names.Add('ps_course_teachers');
  Names.Add('ps_courses');
  Names.Add('ps_subjects');
  Names.Add('ps_teachers');
  Names.Add('ps_schools');
  if FDialect = odMysql then
    Run('set foreign_key_checks = 0')
  else if FDialect = odSqlite then
    Run('pragma foreign_keys = off');
  for Index := 0 to Names.Count - 1 do
    if FDialect = odPostgres then
      Run('drop table if exists ' + Names[Index] + ' cascade')
    else
      Run('drop table if exists ' + Names[Index]);
  if FDialect = odMysql then
    Run('set foreign_key_checks = 1')
  else if FDialect = odSqlite then
    Run('pragma foreign_keys = on');
end;

procedure TSchemaTests.NewUnitOfWork;
begin
  FDatabase := TOrmBasedb.Create();
  FDatabase.Add('main', FConnection);
end;

procedure TSchemaTests.Constraints(const Address: string);
var
  Target: TDbTarget;
  Script: TList<String>;
  Index: Int;
  LongName: string;
begin
  Target := DbParseTarget('main', Address);
  DbLoadDriver(Target.Kind);
  FConnection := TDbConnection.Create('main', Target, 0, 2000);
  NewUnitOfWork();
  FDialect := FDatabase.Dialect('main');
  DropTables();
  Script := OrmSchemaScript(Classes(), FDialect);
  for Index := 0 to Script.Count - 1 do
    Run(Script[Index]);
  AssertEquals(0, OrmSchemaGaps(FDatabase, Classes()).Count);
  { foreign keys are on without asking: basedb turns them on for SQLite }
  AssertEquals('', Refusal('insert into ps_schools (id, name, code) values (1, ''Galilei'', ''GAL'')'));
  AssertEquals('duplicate', Refusal('insert into ps_schools (id, name) values (2, ''Galilei'')'));
  AssertEquals('duplicate', Refusal('insert into ps_schools (id, name, code) values (2, ''Volta'', ''GAL'')'));
  AssertEquals('null', Refusal('insert into ps_schools (id, name) values (2, null)'));
  AssertEquals('link', Refusal('insert into ps_schools (id, name, rector_id) values (2, ''Volta'', 77)'));
  { NULL is not a value: two schools with no code }
  AssertEquals('', Refusal('insert into ps_schools (id, name) values (2, ''Volta'')'));
  AssertEquals('', Refusal('insert into ps_schools (id, name) values (3, ''Fermi'')'));
  LongName := DupeString('x', 61);
  if FDialect = odSqlite then
    { SQLite does not count }
    AssertEquals('', Refusal('insert into ps_schools (id, name) values (4, ''' + LongName + ''')'))
  else
    AssertEquals('length', Refusal('insert into ps_schools (id, name) values (4, ''' + LongName + ''')'));
  AssertEquals('null', Refusal('insert into ps_teachers (id, name, school_id) values (1, ''Rossi'', null)'));
  AssertEquals('link', Refusal('insert into ps_teachers (id, name, school_id) values (1, ''Rossi'', 77)'));
  AssertEquals('link', Refusal('insert into ps_teachers (id, name, school_id, mentor_id) values (1, ''Rossi'', 1, 77)'));
  AssertEquals('', Refusal('insert into ps_teachers (id, name, school_id) values (1, ''Rossi'', 1)'));
  AssertEquals('', Refusal('update ps_schools set rector_id = 1 where id = 1'));
  AssertEquals('link', Refusal('delete from ps_teachers where id = 1'));
  { a text key, declared from the list of the other side; NULL is refused by every database }
  AssertEquals('null', Refusal('insert into ps_subjects (code, title) values (null, ''?'')'));
  AssertEquals('', Refusal('insert into ps_subjects (code, title) values (''MAT'', ''Matematica'')'));
  AssertEquals('link', Refusal('insert into ps_courses (id, subject_code, starts) values (1, ''FIS'', ''2026-09-14'')'));
  AssertEquals('', Refusal('insert into ps_courses (id, subject_code, starts) values (1, ''MAT'', ''2026-09-14'')'));
  { the two columns of the table in the middle }
  AssertEquals('link', Refusal('insert into ps_course_teachers (course_id, teacher_id) values (1, 77)'));
  AssertEquals('link', Refusal('insert into ps_course_teachers (course_id, teacher_id) values (77, 1)'));
  AssertEquals('', Refusal('insert into ps_course_teachers (course_id, teacher_id) values (1, 1)'));
  AssertEquals('link', Refusal('delete from ps_courses where id = 1'));
  { the same tables, made again, under the session }
  DropTables();
  for Index := 0 to Script.Count - 1 do
    Run(Script[Index]);
  TheSession();
  DropTables();
  for Index := 0 to Script.Count - 1 do
    Run(Script[Index]);
  BulkChanges();
  DropTables();
  for Index := 0 to Script.Count - 1 do
    Run(Script[Index]);
  PathsOfManySteps();
  TheDraft();
  DropTables();
end;

function TSchemaTests.Teachers(Session: TOrmSession): string;
var
  Found: TList<TObject>;
  Index: Int;
  Each: TTeacher;
begin
  Found := TList<TObject>.Create();
  Session.CreateQuery('from TTeacher t order by t.id').List(Found);
  Result := '';
  for Index := 0 to Found.Count - 1 do
  begin
    Each := TTeacher(Found[Index]);
    Result := Result + Each.Name + ':' + IntToStr(Each.SchoolId) + ':' + IntToStr(Each.MentorId) + '|';
  end;
end;

{ "update" and "delete" on a table that points to itself, on a Boolean kept as Y or N, on an enumeration,
  with the constraints of real tables. }
procedure TSchemaTests.BulkChanges;
var
  Session: TOrmSession;
  Refused: string;
begin
  NewUnitOfWork();
  Session := TOrmSession.Create(FDatabase);
  Run('insert into ps_schools (id, name) values (1, ''Galilei'')');
  Run('insert into ps_schools (id, name) values (2, ''Volta'')');
  Run('insert into ps_teachers (id, name, school_id) values (1, ''a'', 1)');
  Run('insert into ps_teachers (id, name, school_id, mentor_id) values (2, ''b'', 2, 1)');
  Run('insert into ps_teachers (id, name, school_id, mentor_id) values (3, ''c'', 2, 2)');
  Run('insert into ps_teachers (id, name, school_id, mentor_id) values (4, ''d'', 2, 3)');
  Run('insert into ps_subjects (code, title) values (''MAT'', ''Matematica'')');
  Run('insert into ps_courses (id, subject_code, level, open, starts) values (1, ''MAT'', ''clFirst'', ''Y'', ''2026-09-14'')');
  Run('insert into ps_courses (id, subject_code, level, open, starts) values (2, ''MAT'', ''clSecond'', ''N'', ''2026-10-01'')');
  { the name of the mentor as it was, not as the statement has just made it }
  AssertEquals(3, Session.CreateQuery('update TTeacher t set t.Name = t.Mentor.Name where t.Mentor.id is not null').Execute());
  AssertEquals('a:1:0|a:2:1|b:2:2|c:2:3|', Teachers(Session));
  AssertEquals(1, Session.CreateQuery('update TTeacher t set t.Name = t.Mentor.Mentor.School.Name, t.School = t.Mentor.Mentor.School '
    + 'where t.Mentor.Mentor.School.Name like ''Gal%''').Execute());
  AssertEquals('a:1:0|a:2:1|Galilei:1:2|c:2:3|', Teachers(Session));
  AssertEquals(1, Session.CreateQuery('delete TTeacher t where t.Mentor.Mentor.Mentor.id = 1').Execute());
  AssertEquals(2, Session.CreateQuery('update TTeacher t set t.Mentor = null where t.Mentor is not null').Execute());
  AssertEquals('a:1:0|a:2:0|Galilei:1:0|', Teachers(Session));
  { a table in the middle, from both sides }
  Run('insert into ps_course_teachers (course_id, teacher_id) values (1, 2)');
  AssertEquals(1, Session.CreateQuery('update TCourse c set c.Open = false where exists (select t.id from TCourse x join x.Teachers t where x.id = c.id)').Execute());
  AssertEquals(1, Session.CreateQuery('update TTeacher t set t.Name = ''teaches'' where exists (select c.id from TCourse c where t member of c.Teachers)').Execute());
  { Y and N, from a comparison turned into a value and from another row; an enumeration by what the table has }
  AssertEquals(2, Session.CreateQuery('update TCourse c set c.Open = case when c.Level = ''clFirst'' then true else coalesce(c.Open, true) end, '
    + 'c.Level = :level, c.Starts = (select min(x.Starts) from TCourse x)').SetText('level', 'clSecond').Execute());
  AssertEquals(1, Int(Number('select count(*) from ps_courses where id = 1 and open = ''Y'' and level = ''clSecond'' and starts = ''2026-09-14''')));
  AssertEquals(1, Int(Number('select count(*) from ps_courses where id = 2 and open = ''N'' and level = ''clSecond'' and starts = ''2026-09-14''')));
  AssertEquals(1, Int(Session.CreateQuery('from TCourse c where c.Open and c.Level = ''clSecond''').Count()));
  { what the database refuses is an error of the host, and nothing changes }
  Refused := '';
  try
    Session.CreateQuery('delete from TTeacher').Execute();
  except
    on E: EOrmData do
      Refused := E.Message;
  end;
  AssertTrue(Refused <> '');
  Refused := '';
  try
    Session.CreateQuery('update TTeacher t set t.School = null').Execute();
  except
    on E: EOrmData do
      Refused := E.Message;
  end;
  AssertTrue(Refused <> '');
  AssertEquals(3, Int(Number('select count(*) from ps_teachers where school_id is not null')));
  AssertEquals('read-only-class', ReadOnlyFault(Session));
end;

{ Paths of two steps and more, on a table that points to itself: every object gone through has to be there, the last
  one only if something more than its key is asked. a has no mentor, a is the mentor of b, b of c, c of d. }
procedure TSchemaTests.PathsOfManySteps;
var
  Session: TOrmSession;

  function Names(const Text: string): string;
  var
    Rows: TList<TOrmRow>;
    Index: Int;
  begin
    Rows := TList<TOrmRow>.Create();
    Session.CreateQuery(Text).Rows(Rows);
    Result := '';
    for Index := 0 to Rows.Count - 1 do
      if Rows[Index].IsNull(0) then
        Result := Result + '-'
      else
        Result := Result + Rows[Index].AsText(0);
  end;

  { the teachers an example gives, and how many it counts if they are not as many }
  function Given(Example: TOrmExample): string;
  var
    Found: TList<TObject>;
    Index: Int;
  begin
    Found := TList<TObject>.Create();
    Session.DaoOf('TTeacher').FindFiltered(Example, Found);
    Result := '';
    for Index := 0 to Found.Count - 1 do
      Result := Result + TTeacher(Found[Index]).Name;
    if Int(Session.DaoOf('TTeacher').CountFiltered(Example)) <> Found.Count then
      Result := Result + ' but counted ' + IntToStr(Session.DaoOf('TTeacher').CountFiltered(Example));
  end;

begin
  NewUnitOfWork();
  Session := TOrmSession.Create(FDatabase);
  Run('insert into ps_schools (id, name) values (1, ''Galilei'')');
  Run('insert into ps_teachers (id, name, school_id) values (1, ''a'', 1)');
  Run('insert into ps_teachers (id, name, school_id, mentor_id) values (2, ''b'', 1, 1)');
  Run('insert into ps_teachers (id, name, school_id, mentor_id) values (3, ''c'', 1, 2)');
  Run('insert into ps_teachers (id, name, school_id, mentor_id) values (4, ''d'', 1, 3)');
  AssertEquals('bcd', Names('select t.Name from TTeacher t where t.Mentor.Name <> ''x'' order by t.id'));
  AssertEquals('cd', Names('select t.Name from TTeacher t where t.Mentor.Mentor.Name <> ''x'' or t.id = 1 order by t.id'));
  AssertEquals('cd', Names('select t.Name from TTeacher t order by t.Mentor.Mentor.Name'));
  AssertEquals('d', Names('select t.Name from TTeacher t where t.Mentor.Mentor.Mentor.School.Name = ''Galilei'''));
  AssertEquals('ab', Names('select t.Mentor.Mentor.Name from TTeacher t order by t.id'));
  { the key of the second needs the first and not the second }
  AssertEquals('-12', Names('select t.Mentor.Mentor.id from TTeacher t order by t.id'));
  AssertEquals('b', Names('select t.Name from TTeacher t where t.Mentor.Mentor is null'));
  AssertEquals('bcd', Names('select t.Name from TTeacher t order by t.Mentor.Mentor nulls first, t.id'));
  AssertEquals('3', Names('select count(t.Mentor.Mentor.id) + 1 from TTeacher t'));
  { the path of a join goes in the way of the join }
  AssertEquals('--ab', Names('select m.Name from TTeacher t left join t.Mentor.Mentor m order by t.id'));
  AssertEquals('ab', Names('select m.Name from TTeacher t join t.Mentor.Mentor m order by t.id'));
  AssertEquals('abcd', Names('select t.Name from TTeacher t left join t.Mentor m left join m.Mentor w where w.Name is null or w.id > 0 order by t.id'));
  { and a path from what a left join did not find loses the row }
  AssertEquals('cd', Names('select t.Name from TTeacher t left join t.Mentor m order by m.Mentor.Name'));
  { in the condition of a left join: who has no mentor is lost; who is joined has to have one }
  AssertEquals('a--', Names('select x.Name from TTeacher t left join TTeacher x on x.Name = t.Mentor.Name and t.id = 2 order by t.id'));
  AssertEquals('--b-', Names('select x.Name from TTeacher t left join TTeacher x on x.id = t.id - 1 and x.Mentor.Name = ''a'' order by t.id'));
  { ---- the same paths in the criteria of the DAO ---- }
  AssertEquals('bcd', Given(TOrmExample.Create(nil).WhereText('Mentor.Name', ocNotEqual, 'x')));
  AssertEquals('cd', Given(TOrmExample.Create(nil)
    .AnyOf(TOrmExample.Create(nil).WhereText('Mentor.Mentor.Name', ocNotEqual, 'x').WhereInteger('Id', ocEqual, 1))));
  AssertEquals('cd', Given(TOrmExample.Create(nil).OrderBy('Mentor.Mentor.Name')));
  AssertEquals('d', Given(TOrmExample.Create(nil).WhereText('Mentor.Mentor.Mentor.School.Name', ocEqual, 'Galilei')));
  AssertEquals('b', Given(TOrmExample.Create(nil).WhereNull('Mentor.Mentor.Id')));
  AssertEquals('b', Given(TOrmExample.Create(nil).WhereNull('Mentor.Mentor')));
  AssertEquals('c', Given(TOrmExample.Create(nil).WhereInteger('Mentor.Mentor.id', ocEqual, 1)));
  AssertEquals('bcd', Given(TOrmExample.Create(nil).WhereInteger('Mentor.Id', ocGreater, 0).OrderBy('Id')));
  { two links with the same class at the end are two joins }
  AssertEquals('c', Given(TOrmExample.Create(nil).WhereText('Mentor.Name', ocEqual, 'b').WhereText('Mentor.Mentor.Name', ocEqual, 'a')));
  { LeftJoin of two steps keeps both; of the first one, only who has no mentor at all would stay, and the second step loses it }
  AssertEquals('ab', Given(TOrmExample.Create(nil).LeftJoin('Mentor.Mentor').WhereNull('Mentor.Mentor.Name')));
  AssertEquals('a', Given(TOrmExample.Create(nil).LeftJoin('Mentor.Mentor').WhereNull('Mentor.Name')));
  AssertEquals('ab', Given(TOrmExample.Create(nil).LeftJoin('Mentor').WhereNull('Mentor.Mentor.Id')));
  AssertEquals('cd', Given(TOrmExample.Create(nil).LeftJoin('Mentor').OrderBy('Mentor.Mentor.Name')));
  AssertEquals('4:2', IntToStr(Session.DaoOf('TTeacher').CountSorted(TOrmExample.Create(nil).LeftJoin('Mentor.Mentor'), 'Mentor.Mentor.Name'))
    + ':' + IntToStr(Session.DaoOf('TTeacher').CountSorted(TOrmExample.Create(nil).LeftJoin('Mentor'), 'Mentor.Mentor.Name')));
  { a subquery on the same table, whose path starts from the query around }
  AssertEquals('bd', Names('select t.Name from TTeacher t where t.id = 2 or exists (from TTeacher x where x.Name = t.Mentor.Mentor.Name and x.id = 2) order by t.id'));
  { rows that change }
  AssertEquals(2, Session.CreateQuery('update TTeacher t set t.Name = t.Mentor.Mentor.Name').Execute());
  AssertEquals('abab', Names('select t.Name from TTeacher t order by t.id'));
  AssertEquals(1, Session.CreateQuery('update TTeacher t set t.Name = ''second'' where t.Mentor.Mentor is null').Execute());
  AssertEquals(0, Session.CreateQuery('delete TTeacher t where t.Mentor.Name is null or t.Mentor.Mentor.Name is null').Execute());
  AssertEquals(1, Session.CreateQuery('delete TTeacher t where t.Mentor.Mentor.Name = ''second''').Execute());
  AssertEquals('asecond' + 'a', Names('select t.Name from TTeacher t order by t.id'));
end;

function TSchemaTests.ReadOnlyFault(Session: TOrmSession): string;
begin
  Result := '';
  try
    Session.CreateQuery('update TSchoolName s set s.Name = ''x''');
  except
    on E: EOrmMapping do
      Result := E.Fault;
  end;
end;

{ The usual work on tables with constraints; the library checks nothing, the database does. }
procedure TSchemaTests.TheSession;
var
  Session: TOrmSession;
  Galilei: TSchool;
  Rossi: TTeacher;
  Maths: TSubject;
  Algebra: TCourse;
  Refused: string;
begin
  NewUnitOfWork();
  Session := TOrmSession.Create(FDatabase);
  Galilei := TSchool.Create();
  Galilei.Name := 'Galilei';
  AssertTrue(Session.Persist(Galilei) > 0);
  Rossi := TTeacher.Create();
  Rossi.Name := 'Rossi';
  Rossi.SchoolId := Galilei.Id;
  AssertTrue(Session.Persist(Rossi) > 0);
  Galilei.RectorId := Rossi.Id;
  Maths := TSubject.Create();
  Maths.Code := 'MAT';
  Session.Persist(Maths);
  Algebra := TCourse.Create();
  Algebra.SubjectCode := 'MAT';
  Algebra.Level := clSecond;
  Algebra.Open := True;
  Algebra.Starts := MakeDate(2026, 9, 14);
  Algebra.Teachers.Add(Rossi);
  AssertTrue(Session.Persist(Algebra) > 0);
  Session.Flush();
  AssertEquals(1, Int(Number('select count(*) from ps_schools where rector_id = ' + IntToStr(Rossi.Id))));
  AssertEquals(1, Int(Number('select count(*) from ps_course_teachers')));
  AssertEquals(1, Int(Number('select count(*) from ps_courses where level = ''clSecond'' and open = ''Y''')));
  { a teacher with no school: the zero is a NULL, and the column refuses it }
  Refused := '';
  try
    Session.Persist(TTeacher.Create());
  except
    on E: EOrmData do
      Refused := E.Message;
  end;
  AssertTrue(Refused <> '');
  { a date never given is a NULL too }
  Refused := '';
  try
    Session.Persist(TCourse.Create());
  except
    on E: EOrmData do
      Refused := E.Message;
  end;
  AssertTrue(Refused <> '');
  { a course takes its rows in the middle with it }
  Session.Remove(Algebra);
  Session.Flush();
  AssertEquals(0, Int(Number('select count(*) from ps_course_teachers')));
  AssertEquals(0, Int(Number('select count(*) from ps_courses')));
end;

{ Columns and tables that appeared in the classes later, on tables that have rows. }
procedure TSchemaTests.TheDraft;
var
  Draft: TList<String>;
  Index, Position: Int;
  Added, Later: string;
begin
  DropTables();
  if FDialect = odMysql then
  begin
    Run('create table ps_schools (id bigint auto_increment primary key) default charset=utf8mb4');
    Run('create table ps_subjects (code varchar(12) primary key, title text) default charset=utf8mb4');
    Run('create table ps_courses (id bigint auto_increment primary key, level varchar(10), open varchar(1)) default charset=utf8mb4');
  end
  else if FDialect = odPostgres then
  begin
    Run('create table ps_schools (id bigserial primary key)');
    Run('create table ps_subjects (code varchar(12) primary key, title text)');
    Run('create table ps_courses (id bigserial primary key, level varchar(10), open varchar(1))');
  end
  else
  begin
    Run('create table ps_schools (id integer primary key)');
    Run('create table ps_subjects (code varchar(12) primary key, title text)');
    Run('create table ps_courses (id integer primary key, level varchar(10), open varchar(1))');
  end;
  Run('insert into ps_schools (id) values (1)');
  Run('insert into ps_schools (id) values (2)');
  Run('insert into ps_courses (id) values (1)');
  NewUnitOfWork();
  Draft := OrmSchemaDraft(FDatabase, Classes());
  { the table of the teachers and the one in the middle are missing, and columns of the others }
  Added := Statement('alter table ps_schools add column rector_id ', Draft);
  Later := '';
  case FDialect of
    odSqlite:
    begin
      AssertEquals('alter table ps_schools add column rector_id integer constraint fk_ps_schools_rector_id references ps_teachers (id)', Added);
      AssertEquals('-- ps_schools.name is «not null» in the mapping: SQLite cannot add that to a table that is there, the table must be made again'
        + #10 + 'alter table ps_schools add column name varchar(60)', Statement('-- ps_schools.name ', Draft));
      AssertEquals('create unique index ux_ps_schools_name on ps_schools (name)', Statement('create unique index ux_ps_schools_name ', Draft));
    end;
    odPostgres:
    begin
      AssertEquals('alter table ps_schools add column rector_id bigint, add constraint fk_ps_schools_rector_id foreign key (rector_id) '
        + 'references ps_teachers (id)', Added);
      Later := 'alter table ps_schools alter column name set not null';
      AssertEquals('-- ps_schools.name is «not null» in the mapping: once every row has a value: ' + Later
        + #10 + 'alter table ps_schools add column name varchar(60) unique', Statement('-- ps_schools.name ', Draft));
      AssertEquals('alter table ps_schools add column code text unique', Statement('alter table ps_schools add column code ', Draft));
    end;
    odMysql:
    begin
      Later := 'alter table ps_schools modify column name varchar(60) not null';
      AssertEquals('-- ps_schools.name is «not null» in the mapping: once every row has a value: ' + Later
        + #10 + 'alter table ps_schools add column name varchar(60) unique', Statement('-- ps_schools.name ', Draft));
      AssertEquals('alter table ps_schools add column code varchar(190) unique', Statement('alter table ps_schools add column code ', Draft));
    end;
  end;
  { where the order counts, the table pointed to comes before the column }
  if FDialect <> odSqlite then
  begin
    Position := -1;
    for Index := 0 to Draft.Count - 1 do
      if Pos('create table ps_teachers ', Draft[Index]) = 0 then
        Position := Index;
    AssertTrue((Position >= 0) and (Position < Draft.IndexOf(Added)));
  end;
  { no semicolon inside: who saves the draft adds one after each }
  for Index := 0 to Draft.Count - 1 do
  begin
    AssertTrue(Pos(';', Draft[Index]) < 0);
    Run(Draft[Index]);
  end;
  NewUnitOfWork();
  AssertEquals(0, OrmSchemaGaps(FDatabase, Classes()).Count);
  AssertEquals(0, OrmSchemaDraft(FDatabase, Classes()).Count);
  { what was added holds }
  AssertEquals('', Refusal('update ps_schools set name = ''Galilei'' where id = 1'));
  AssertEquals('duplicate', Refusal('update ps_schools set name = ''Galilei'' where id = 2'));
  AssertEquals('link', Refusal('update ps_schools set rector_id = 77 where id = 1'));
  AssertEquals('link', Refusal('update ps_courses set subject_code = ''FIS'' where id = 1'));
  AssertEquals('link', Refusal('insert into ps_course_teachers (course_id, teacher_id) values (1, 77)'));
  { the not null, once the rows are filled }
  if Later <> '' then
  begin
    AssertEquals('', Refusal('update ps_schools set name = ''Volta'' where id = 2'));
    AssertEquals('', Refusal(Later));
    AssertEquals('null', Refusal('update ps_schools set name = null where id = 2'));
    AssertEquals('duplicate', Refusal('update ps_schools set name = ''Galilei'' where id = 2'));
  end;
end;

procedure TSchemaTests.ConstraintsOnSqlite;
begin
  Constraints(FFolder + '/constraints.sqlite');
end;

procedure TSchemaTests.OnServer(const Variable: string);
begin
  if DbEnvironment(Variable) <> '' then
    Constraints(DbEnvironment(Variable));
end;

procedure TSchemaTests.ConstraintsOnPostgres;
begin
  OnServer('PASBERNATE_TEST_PG');
end;

procedure TSchemaTests.ConstraintsOnMariaDb;
begin
  OnServer('PASBERNATE_TEST_MYSQL');
end;

procedure TSchemaTests.ConstraintsOnMysql;
begin
  OnServer('PASBERNATE_TEST_MYSQL8');
end;

initialization
  RegisterTest(TSchemaTests);

end.
