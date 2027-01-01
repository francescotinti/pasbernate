(* Written by the pasbernate generator: do not edit, run it again.
   Descriptors of: TSchool, TSchoolName, TTeacher, TSubject, TCourse. *)
unit schooldescriptors;

interface

uses
  SysUtils, Generics.Collections, DateUtils, pasbernate.mapping, pasbernate.meta, pasbernate.faults, school;

type
  TSchoolOrm = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

  TSchoolNameOrm = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

  TTeacherOrm = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

  TSubjectOrm = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

  TCourseOrm = class(TOrmClass)
  public
    constructor Create;
    function TypeName: string; override;
    function NewObject: TObject; override;
    procedure Declare(Entity: TObject; Into: TOrmMapping); override;
    function Load(Entity: TObject; Found: TOrmProperty): TOrmValue; override;
    procedure Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue); override;
    function Child(Entity: TObject; const Name: string): TObject; override;
    procedure SetChild(Entity: TObject; const Name: string; Value: TObject); override;
    function ItemCount(Entity: TObject; const Name: string): Int; override;
    function Item(Entity: TObject; const Name: string; Index: Int): TObject; override;
    procedure AddItem(Entity: TObject; const Name: string; Value: TObject); override;
  end;

implementation

constructor TSchoolOrm.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, True);
  AddProperty('Name', okText, True, True);
  AddProperty('Code', okText, True, True);
  AddProperty('RectorId', okInteger, True, True);
  AddNested('Rector', 'TTeacher', False, True, True);
end;

function TSchoolOrm.TypeName: string;
begin
  Result := 'TSchool';
end;

function TSchoolOrm.NewObject: TObject;
begin
  Result := TSchool.Create();
end;

procedure TSchoolOrm.Declare(Entity: TObject; Into: TOrmMapping);
begin
  TSchool(Entity).Mapping(Into);
end;

function TSchoolOrm.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TSchool;
begin
  Given := TSchool(Entity);
  if Found.LowerName = 'id' then
    Exit(OrmInteger(Given.Id));
  if Found.LowerName = 'name' then
    Exit(OrmText(Given.Name));
  if Found.LowerName = 'code' then
    Exit(OrmText(Given.Code));
  if Found.LowerName = 'rectorid' then
    Exit(OrmInteger(Given.RectorId));
  Result := OrmText('');
end;

procedure TSchoolOrm.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TSchool;
begin
  Given := TSchool(Entity);
  if Found.LowerName = 'id' then
    Given.Id := Value.IntValue;
  if Found.LowerName = 'name' then
    Given.Name := Value.Text;
  if Found.LowerName = 'code' then
    Given.Code := Value.Text;
  if Found.LowerName = 'rectorid' then
    Given.RectorId := Value.IntValue;
end;

function TSchoolOrm.Child(Entity: TObject; const Name: string): TObject;
var
  Given: TSchool;
begin
  Given := TSchool(Entity);
  Result := nil;
  if Name = 'rector' then
    Result := Given.Rector;
end;

procedure TSchoolOrm.SetChild(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TSchool;
begin
  Given := TSchool(Entity);
  if Name = 'rector' then
    Given.Rector := TTeacher(Value);
end;

function TSchoolOrm.ItemCount(Entity: TObject; const Name: string): Int;
var
  Given: TSchool;
begin
  Given := TSchool(Entity);
  Result := 0;
end;

function TSchoolOrm.Item(Entity: TObject; const Name: string; Index: Int): TObject;
var
  Given: TSchool;
begin
  Given := TSchool(Entity);
  Result := nil;
end;

procedure TSchoolOrm.AddItem(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TSchool;
begin
  Given := TSchool(Entity);
end;

constructor TSchoolNameOrm.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, True);
  AddProperty('Name', okText, True, True);
end;

function TSchoolNameOrm.TypeName: string;
begin
  Result := 'TSchoolName';
end;

function TSchoolNameOrm.NewObject: TObject;
begin
  Result := TSchoolName.Create();
end;

procedure TSchoolNameOrm.Declare(Entity: TObject; Into: TOrmMapping);
begin
  TSchoolName(Entity).Mapping(Into);
end;

function TSchoolNameOrm.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TSchoolName;
begin
  Given := TSchoolName(Entity);
  if Found.LowerName = 'id' then
    Exit(OrmInteger(Given.Id));
  if Found.LowerName = 'name' then
    Exit(OrmText(Given.Name));
  Result := OrmText('');
end;

procedure TSchoolNameOrm.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TSchoolName;
begin
  Given := TSchoolName(Entity);
  if Found.LowerName = 'id' then
    Given.Id := Value.IntValue;
  if Found.LowerName = 'name' then
    Given.Name := Value.Text;
end;

function TSchoolNameOrm.Child(Entity: TObject; const Name: string): TObject;
var
  Given: TSchoolName;
begin
  Given := TSchoolName(Entity);
  Result := nil;
end;

procedure TSchoolNameOrm.SetChild(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TSchoolName;
begin
  Given := TSchoolName(Entity);
end;

function TSchoolNameOrm.ItemCount(Entity: TObject; const Name: string): Int;
var
  Given: TSchoolName;
begin
  Given := TSchoolName(Entity);
  Result := 0;
end;

function TSchoolNameOrm.Item(Entity: TObject; const Name: string; Index: Int): TObject;
var
  Given: TSchoolName;
begin
  Given := TSchoolName(Entity);
  Result := nil;
end;

procedure TSchoolNameOrm.AddItem(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TSchoolName;
begin
  Given := TSchoolName(Entity);
end;

constructor TTeacherOrm.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, True);
  AddProperty('Name', okText, True, True);
  AddProperty('SchoolId', okInteger, True, True);
  AddProperty('MentorId', okInteger, True, True);
  AddNested('School', 'TSchool', False, True, True);
  AddNested('Mentor', 'TTeacher', False, True, True);
end;

function TTeacherOrm.TypeName: string;
begin
  Result := 'TTeacher';
end;

function TTeacherOrm.NewObject: TObject;
begin
  Result := TTeacher.Create();
end;

procedure TTeacherOrm.Declare(Entity: TObject; Into: TOrmMapping);
begin
  TTeacher(Entity).Mapping(Into);
end;

function TTeacherOrm.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TTeacher;
begin
  Given := TTeacher(Entity);
  if Found.LowerName = 'id' then
    Exit(OrmInteger(Given.Id));
  if Found.LowerName = 'name' then
    Exit(OrmText(Given.Name));
  if Found.LowerName = 'schoolid' then
    Exit(OrmInteger(Given.SchoolId));
  if Found.LowerName = 'mentorid' then
    Exit(OrmInteger(Given.MentorId));
  Result := OrmText('');
end;

procedure TTeacherOrm.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TTeacher;
begin
  Given := TTeacher(Entity);
  if Found.LowerName = 'id' then
    Given.Id := Value.IntValue;
  if Found.LowerName = 'name' then
    Given.Name := Value.Text;
  if Found.LowerName = 'schoolid' then
    Given.SchoolId := Value.IntValue;
  if Found.LowerName = 'mentorid' then
    Given.MentorId := Value.IntValue;
end;

function TTeacherOrm.Child(Entity: TObject; const Name: string): TObject;
var
  Given: TTeacher;
begin
  Given := TTeacher(Entity);
  Result := nil;
  if Name = 'school' then
    Result := Given.School;
  if Name = 'mentor' then
    Result := Given.Mentor;
end;

procedure TTeacherOrm.SetChild(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TTeacher;
begin
  Given := TTeacher(Entity);
  if Name = 'school' then
    Given.School := TSchool(Value);
  if Name = 'mentor' then
    Given.Mentor := TTeacher(Value);
end;

function TTeacherOrm.ItemCount(Entity: TObject; const Name: string): Int;
var
  Given: TTeacher;
begin
  Given := TTeacher(Entity);
  Result := 0;
end;

function TTeacherOrm.Item(Entity: TObject; const Name: string; Index: Int): TObject;
var
  Given: TTeacher;
begin
  Given := TTeacher(Entity);
  Result := nil;
end;

procedure TTeacherOrm.AddItem(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TTeacher;
begin
  Given := TTeacher(Entity);
end;

constructor TSubjectOrm.Create;
begin
  inherited Create();
  AddProperty('Code', okText, True, True);
  AddProperty('Title', okText, True, True);
  AddNested('Courses', 'TCourse', True, True, True);
end;

function TSubjectOrm.TypeName: string;
begin
  Result := 'TSubject';
end;

function TSubjectOrm.NewObject: TObject;
begin
  Result := TSubject.Create();
end;

procedure TSubjectOrm.Declare(Entity: TObject; Into: TOrmMapping);
begin
  TSubject(Entity).Mapping(Into);
end;

function TSubjectOrm.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TSubject;
begin
  Given := TSubject(Entity);
  if Found.LowerName = 'code' then
    Exit(OrmText(Given.Code));
  if Found.LowerName = 'title' then
    Exit(OrmText(Given.Title));
  Result := OrmText('');
end;

procedure TSubjectOrm.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TSubject;
begin
  Given := TSubject(Entity);
  if Found.LowerName = 'code' then
    Given.Code := Value.Text;
  if Found.LowerName = 'title' then
    Given.Title := Value.Text;
end;

function TSubjectOrm.Child(Entity: TObject; const Name: string): TObject;
var
  Given: TSubject;
begin
  Given := TSubject(Entity);
  Result := nil;
end;

procedure TSubjectOrm.SetChild(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TSubject;
begin
  Given := TSubject(Entity);
end;

function TSubjectOrm.ItemCount(Entity: TObject; const Name: string): Int;
var
  Given: TSubject;
begin
  Given := TSubject(Entity);
  Result := 0;
  if (Name = 'courses') and (Given.Courses <> nil) then
    Result := Given.Courses.Count;
end;

function TSubjectOrm.Item(Entity: TObject; const Name: string; Index: Int): TObject;
var
  Given: TSubject;
begin
  Given := TSubject(Entity);
  Result := nil;
  if Name = 'courses' then
    Result := Given.Courses[Index];
end;

procedure TSubjectOrm.AddItem(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TSubject;
begin
  Given := TSubject(Entity);
  if Name = 'courses' then
  begin
    if Given.Courses = nil then
      Given.Courses := TList<TCourse>.Create();
    Given.Courses.Add(TCourse(Value));
  end;
end;

constructor TCourseOrm.Create;
begin
  inherited Create();
  AddProperty('Id', okInteger, True, True);
  AddProperty('SubjectCode', okText, True, True);
  AddProperty('Level', okEnum, True, True);
  AddProperty('Open', okBoolean, True, True);
  AddProperty('Starts', okDate, True, True);
  AddNested('Subject', 'TSubject', False, True, True);
  AddNested('Teachers', 'TTeacher', True, True, True);
end;

function TCourseOrm.TypeName: string;
begin
  Result := 'TCourse';
end;

function TCourseOrm.NewObject: TObject;
begin
  Result := TCourse.Create();
end;

procedure TCourseOrm.Declare(Entity: TObject; Into: TOrmMapping);
begin
  TCourse(Entity).Mapping(Into);
end;

function TCourseOrm.Load(Entity: TObject; Found: TOrmProperty): TOrmValue;
var
  Given: TCourse;
begin
  Given := TCourse(Entity);
  if Found.LowerName = 'id' then
    Exit(OrmInteger(Given.Id));
  if Found.LowerName = 'subjectcode' then
    Exit(OrmText(Given.SubjectCode));
  if Found.LowerName = 'level' then
    Exit(OrmEnum(TCourseLevel.NameOf(Given.Level), Ord(Given.Level)));
  if Found.LowerName = 'open' then
    Exit(OrmBoolean(Given.Open));
  if Found.LowerName = 'starts' then
    Exit(OrmDate(Given.Starts));
  Result := OrmText('');
end;

procedure TCourseOrm.Store(Entity: TObject; Found: TOrmProperty; const Value: TOrmValue);
var
  Given: TCourse;
  EnumLevel: TCourseLevel;
begin
  Given := TCourse(Entity);
  if Found.LowerName = 'id' then
    Given.Id := Value.IntValue;
  if Found.LowerName = 'subjectcode' then
    Given.SubjectCode := Value.Text;
  if Found.LowerName = 'level' then
  begin
    EnumLevel := Low(TCourseLevel);
    if Value.Kind = okInteger then
    begin
      if TCourseLevel.NameOf(TCourseLevel(Value.IntValue)) <> '' then
        EnumLevel := TCourseLevel(Value.IntValue)
      else if Value.IntValue <> 0 then
        raise OrmEnumRefused('TCourse', 'Level', IntToStr(Value.IntValue));
    end
    else if (Value.Text <> '') and not TCourseLevel.TryFromName(Value.Text, EnumLevel) then
      raise OrmEnumRefused('TCourse', 'Level', Value.Text);
    Given.Level := EnumLevel;
  end;
  if Found.LowerName = 'open' then
    Given.Open := Value.IntValue <> 0;
  if Found.LowerName = 'starts' then
    Given.Starts := Value.Date;
end;

function TCourseOrm.Child(Entity: TObject; const Name: string): TObject;
var
  Given: TCourse;
begin
  Given := TCourse(Entity);
  Result := nil;
  if Name = 'subject' then
    Result := Given.Subject;
end;

procedure TCourseOrm.SetChild(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TCourse;
begin
  Given := TCourse(Entity);
  if Name = 'subject' then
    Given.Subject := TSubject(Value);
end;

function TCourseOrm.ItemCount(Entity: TObject; const Name: string): Int;
var
  Given: TCourse;
begin
  Given := TCourse(Entity);
  Result := 0;
  if (Name = 'teachers') and (Given.Teachers <> nil) then
    Result := Given.Teachers.Count;
end;

function TCourseOrm.Item(Entity: TObject; const Name: string; Index: Int): TObject;
var
  Given: TCourse;
begin
  Given := TCourse(Entity);
  Result := nil;
  if Name = 'teachers' then
    Result := Given.Teachers[Index];
end;

procedure TCourseOrm.AddItem(Entity: TObject; const Name: string; Value: TObject);
var
  Given: TCourse;
begin
  Given := TCourse(Entity);
  if Name = 'teachers' then
  begin
    if Given.Teachers = nil then
      Given.Teachers := TList<TTeacher>.Create();
    Given.Teachers.Add(TTeacher(Value));
  end;
end;

initialization
  OrmClasses().Add(TSchoolOrm.Create());
  OrmClasses().Add(TSchoolNameOrm.Create());
  OrmClasses().Add(TTeacherOrm.Create());
  OrmClasses().Add(TSubjectOrm.Create());
  OrmClasses().Add(TCourseOrm.Create());

end.
