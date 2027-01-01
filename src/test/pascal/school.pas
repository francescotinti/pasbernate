{ Classes for the tests of the schema with lengths and constraints: schools, teachers, subjects and
  courses. A school has a rector, who is a teacher, and a teacher has a school: two tables that
  point to each other; a teacher can have a mentor: a table that points to itself.
  schooldescriptors.pas is what the generator writes from this file:

      tools/descriptors/target/pasbernate-descriptors --unit=schooldescriptors --output=src/test/pascal/schooldescriptors.pas \
        src/test/pascal/school.pas }
unit school;

interface

uses
  SysUtils, Generics.Collections, DateUtils, pasbernate.mapping, pasbernate.meta;

type
  TSubject = class;
  TCourse = class;
  TTeacher = class;

  TCourseLevel = (clFirst, clSecond);

  TSchool = class
  public
    Id: Int64;
    Name, Code: string;
    RectorId: Int64;
    Rector: TTeacher;
    procedure Mapping(Into: TOrmMapping);
  end;

  { The same table with fewer columns; it says nothing about lengths or constraints. }
  TSchoolName = class
  public
    Id: Int64;
    Name: string;
    procedure Mapping(Into: TOrmMapping);
  end;

  TTeacher = class
  public
    Id: Int64;
    Name: string;
    SchoolId, MentorId: Int64;
    School: TSchool;
    Mentor: TTeacher;
    procedure Mapping(Into: TOrmMapping);
  end;

  TSubject = class
  public
    Code, Title: string;
    Courses: TList<TCourse>;
    constructor Create;
    procedure Mapping(Into: TOrmMapping);
  end;

  TCourse = class
  public
    Id: Int64;
    SubjectCode: string;
    Level: TCourseLevel;
    Open: Boolean;
    Starts: TDate;
    Subject: TSubject;
    Teachers: TList<TTeacher>;
    constructor Create;
    procedure Mapping(Into: TOrmMapping);
  end;

implementation

procedure TSchool.Mapping(Into: TOrmMapping);
begin
  Into.Table('ps_schools');
  Into.Database('main');
  Into.Length('Name', 60);
  Into.NotNull('Name');
  Into.Unique('Name');
  { unique with no length, and it can be missing }
  Into.Unique('Code');
  Into.EmptyIsNull('Code');
  Into.EmptyIsNull('RectorId');
  Into.Reference('Rector', 'RectorId');
  Into.ForeignKey('Rector');
end;

procedure TSchoolName.Mapping(Into: TOrmMapping);
begin
  Into.Table('ps_schools');
  Into.Database('main');
  Into.ReadOnly();
end;

procedure TTeacher.Mapping(Into: TOrmMapping);
begin
  Into.Table('ps_teachers');
  Into.Database('main');
  Into.Length('Name', 80);
  { a teacher must have a school: a zero is written as NULL, and the column refuses it }
  Into.EmptyIsNull('SchoolId');
  Into.NotNull('SchoolId');
  Into.ForeignKey('School');
  Into.Reference('School', 'SchoolId');
  Into.EmptyIsNull('MentorId');
  Into.Reference('Mentor', 'MentorId');
  Into.ForeignKey('Mentor');
end;

constructor TSubject.Create;
begin
  Courses := TList<TCourse>.Create();
end;

procedure TSubject.Mapping(Into: TOrmMapping);
begin
  Into.Table('ps_subjects');
  Into.Database('main');
  Into.Key('Code');
  Into.Length('Code', 12);
  Into.NotNull('Code');
  Into.Children('Courses', 'SubjectCode');
  { the column is in the table of the courses }
  Into.ForeignKey('Courses');
end;

constructor TCourse.Create;
begin
  Teachers := TList<TTeacher>.Create();
end;

procedure TCourse.Mapping(Into: TOrmMapping);
begin
  Into.Table('ps_courses');
  Into.Database('main');
  Into.Reference('Subject', 'SubjectCode');
  Into.Length('Level', 10);
  Into.BooleanAs('Open', 'Y', 'N');
  Into.Length('Open', 1);
  Into.NotNull('Starts');
  Into.ManyToMany('Teachers', 'ps_course_teachers', 'course_id', 'teacher_id', 'Name');
  Into.ForeignKey('Teachers');
end;

end.
