// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'github.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$GhEvent {

 String get at;
/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$GhEventCopyWith<GhEvent> get copyWith => _$GhEventCopyWithImpl<GhEvent>(this as GhEvent, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is GhEvent&&(identical(other.at, at) || other.at == at));
}


@override
int get hashCode => Object.hash(runtimeType,at);

@override
String toString() {
  return 'GhEvent(at: $at)';
}


}

/// @nodoc
abstract mixin class $GhEventCopyWith<$Res>  {
  factory $GhEventCopyWith(GhEvent value, $Res Function(GhEvent) _then) = _$GhEventCopyWithImpl;
@useResult
$Res call({
 String at
});




}
/// @nodoc
class _$GhEventCopyWithImpl<$Res>
    implements $GhEventCopyWith<$Res> {
  _$GhEventCopyWithImpl(this._self, this._then);

  final GhEvent _self;
  final $Res Function(GhEvent) _then;

/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? at = null,}) {
  return _then(_self.copyWith(
at: null == at ? _self.at : at // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [GhEvent].
extension GhEventPatterns on GhEvent {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( GhEvent_Comment value)?  comment,TResult Function( GhEvent_Review value)?  review,TResult Function( GhEvent_Commit value)?  commit,TResult Function( GhEvent_Note value)?  note,required TResult orElse(),}){
final _that = this;
switch (_that) {
case GhEvent_Comment() when comment != null:
return comment(_that);case GhEvent_Review() when review != null:
return review(_that);case GhEvent_Commit() when commit != null:
return commit(_that);case GhEvent_Note() when note != null:
return note(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( GhEvent_Comment value)  comment,required TResult Function( GhEvent_Review value)  review,required TResult Function( GhEvent_Commit value)  commit,required TResult Function( GhEvent_Note value)  note,}){
final _that = this;
switch (_that) {
case GhEvent_Comment():
return comment(_that);case GhEvent_Review():
return review(_that);case GhEvent_Commit():
return commit(_that);case GhEvent_Note():
return note(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( GhEvent_Comment value)?  comment,TResult? Function( GhEvent_Review value)?  review,TResult? Function( GhEvent_Commit value)?  commit,TResult? Function( GhEvent_Note value)?  note,}){
final _that = this;
switch (_that) {
case GhEvent_Comment() when comment != null:
return comment(_that);case GhEvent_Review() when review != null:
return review(_that);case GhEvent_Commit() when commit != null:
return commit(_that);case GhEvent_Note() when note != null:
return note(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( int id,  GhUser author,  String body,  String at)?  comment,TResult Function( int id,  GhUser author,  String state,  String body,  String at,  List<GhLineComment> comments)?  review,TResult Function( String sha,  String message,  String author,  String at)?  commit,TResult Function( String kind,  GhUser actor,  String text,  String at,  GhLabel? label)?  note,required TResult orElse(),}) {final _that = this;
switch (_that) {
case GhEvent_Comment() when comment != null:
return comment(_that.id,_that.author,_that.body,_that.at);case GhEvent_Review() when review != null:
return review(_that.id,_that.author,_that.state,_that.body,_that.at,_that.comments);case GhEvent_Commit() when commit != null:
return commit(_that.sha,_that.message,_that.author,_that.at);case GhEvent_Note() when note != null:
return note(_that.kind,_that.actor,_that.text,_that.at,_that.label);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( int id,  GhUser author,  String body,  String at)  comment,required TResult Function( int id,  GhUser author,  String state,  String body,  String at,  List<GhLineComment> comments)  review,required TResult Function( String sha,  String message,  String author,  String at)  commit,required TResult Function( String kind,  GhUser actor,  String text,  String at,  GhLabel? label)  note,}) {final _that = this;
switch (_that) {
case GhEvent_Comment():
return comment(_that.id,_that.author,_that.body,_that.at);case GhEvent_Review():
return review(_that.id,_that.author,_that.state,_that.body,_that.at,_that.comments);case GhEvent_Commit():
return commit(_that.sha,_that.message,_that.author,_that.at);case GhEvent_Note():
return note(_that.kind,_that.actor,_that.text,_that.at,_that.label);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( int id,  GhUser author,  String body,  String at)?  comment,TResult? Function( int id,  GhUser author,  String state,  String body,  String at,  List<GhLineComment> comments)?  review,TResult? Function( String sha,  String message,  String author,  String at)?  commit,TResult? Function( String kind,  GhUser actor,  String text,  String at,  GhLabel? label)?  note,}) {final _that = this;
switch (_that) {
case GhEvent_Comment() when comment != null:
return comment(_that.id,_that.author,_that.body,_that.at);case GhEvent_Review() when review != null:
return review(_that.id,_that.author,_that.state,_that.body,_that.at,_that.comments);case GhEvent_Commit() when commit != null:
return commit(_that.sha,_that.message,_that.author,_that.at);case GhEvent_Note() when note != null:
return note(_that.kind,_that.actor,_that.text,_that.at,_that.label);case _:
  return null;

}
}

}

/// @nodoc


class GhEvent_Comment extends GhEvent {
  const GhEvent_Comment({required this.id, required this.author, required this.body, required this.at}): super._();
  

 final  int id;
 final  GhUser author;
 final  String body;
@override final  String at;

/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$GhEvent_CommentCopyWith<GhEvent_Comment> get copyWith => _$GhEvent_CommentCopyWithImpl<GhEvent_Comment>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is GhEvent_Comment&&(identical(other.id, id) || other.id == id)&&(identical(other.author, author) || other.author == author)&&(identical(other.body, body) || other.body == body)&&(identical(other.at, at) || other.at == at));
}


@override
int get hashCode => Object.hash(runtimeType,id,author,body,at);

@override
String toString() {
  return 'GhEvent.comment(id: $id, author: $author, body: $body, at: $at)';
}


}

/// @nodoc
abstract mixin class $GhEvent_CommentCopyWith<$Res> implements $GhEventCopyWith<$Res> {
  factory $GhEvent_CommentCopyWith(GhEvent_Comment value, $Res Function(GhEvent_Comment) _then) = _$GhEvent_CommentCopyWithImpl;
@override @useResult
$Res call({
 int id, GhUser author, String body, String at
});




}
/// @nodoc
class _$GhEvent_CommentCopyWithImpl<$Res>
    implements $GhEvent_CommentCopyWith<$Res> {
  _$GhEvent_CommentCopyWithImpl(this._self, this._then);

  final GhEvent_Comment _self;
  final $Res Function(GhEvent_Comment) _then;

/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? author = null,Object? body = null,Object? at = null,}) {
  return _then(GhEvent_Comment(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as GhUser,body: null == body ? _self.body : body // ignore: cast_nullable_to_non_nullable
as String,at: null == at ? _self.at : at // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class GhEvent_Review extends GhEvent {
  const GhEvent_Review({required this.id, required this.author, required this.state, required this.body, required this.at, required  List<GhLineComment> comments}): _comments = comments,super._();
  

 final  int id;
 final  GhUser author;
/// `APPROVED`, `CHANGES_REQUESTED`, `COMMENTED` or `DISMISSED`.
 final  String state;
 final  String body;
@override final  String at;
/// Comments on lines of the diff, with their file.
 final  List<GhLineComment> _comments;
/// Comments on lines of the diff, with their file.
 List<GhLineComment> get comments {
  if (_comments is EqualUnmodifiableListView) return _comments;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_comments);
}


/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$GhEvent_ReviewCopyWith<GhEvent_Review> get copyWith => _$GhEvent_ReviewCopyWithImpl<GhEvent_Review>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is GhEvent_Review&&(identical(other.id, id) || other.id == id)&&(identical(other.author, author) || other.author == author)&&(identical(other.state, state) || other.state == state)&&(identical(other.body, body) || other.body == body)&&(identical(other.at, at) || other.at == at)&&const DeepCollectionEquality().equals(other._comments, _comments));
}


@override
int get hashCode => Object.hash(runtimeType,id,author,state,body,at,const DeepCollectionEquality().hash(_comments));

@override
String toString() {
  return 'GhEvent.review(id: $id, author: $author, state: $state, body: $body, at: $at, comments: $comments)';
}


}

/// @nodoc
abstract mixin class $GhEvent_ReviewCopyWith<$Res> implements $GhEventCopyWith<$Res> {
  factory $GhEvent_ReviewCopyWith(GhEvent_Review value, $Res Function(GhEvent_Review) _then) = _$GhEvent_ReviewCopyWithImpl;
@override @useResult
$Res call({
 int id, GhUser author, String state, String body, String at, List<GhLineComment> comments
});




}
/// @nodoc
class _$GhEvent_ReviewCopyWithImpl<$Res>
    implements $GhEvent_ReviewCopyWith<$Res> {
  _$GhEvent_ReviewCopyWithImpl(this._self, this._then);

  final GhEvent_Review _self;
  final $Res Function(GhEvent_Review) _then;

/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? author = null,Object? state = null,Object? body = null,Object? at = null,Object? comments = null,}) {
  return _then(GhEvent_Review(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as GhUser,state: null == state ? _self.state : state // ignore: cast_nullable_to_non_nullable
as String,body: null == body ? _self.body : body // ignore: cast_nullable_to_non_nullable
as String,at: null == at ? _self.at : at // ignore: cast_nullable_to_non_nullable
as String,comments: null == comments ? _self._comments : comments // ignore: cast_nullable_to_non_nullable
as List<GhLineComment>,
  ));
}


}

/// @nodoc


class GhEvent_Commit extends GhEvent {
  const GhEvent_Commit({required this.sha, required this.message, required this.author, required this.at}): super._();
  

 final  String sha;
 final  String message;
 final  String author;
@override final  String at;

/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$GhEvent_CommitCopyWith<GhEvent_Commit> get copyWith => _$GhEvent_CommitCopyWithImpl<GhEvent_Commit>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is GhEvent_Commit&&(identical(other.sha, sha) || other.sha == sha)&&(identical(other.message, message) || other.message == message)&&(identical(other.author, author) || other.author == author)&&(identical(other.at, at) || other.at == at));
}


@override
int get hashCode => Object.hash(runtimeType,sha,message,author,at);

@override
String toString() {
  return 'GhEvent.commit(sha: $sha, message: $message, author: $author, at: $at)';
}


}

/// @nodoc
abstract mixin class $GhEvent_CommitCopyWith<$Res> implements $GhEventCopyWith<$Res> {
  factory $GhEvent_CommitCopyWith(GhEvent_Commit value, $Res Function(GhEvent_Commit) _then) = _$GhEvent_CommitCopyWithImpl;
@override @useResult
$Res call({
 String sha, String message, String author, String at
});




}
/// @nodoc
class _$GhEvent_CommitCopyWithImpl<$Res>
    implements $GhEvent_CommitCopyWith<$Res> {
  _$GhEvent_CommitCopyWithImpl(this._self, this._then);

  final GhEvent_Commit _self;
  final $Res Function(GhEvent_Commit) _then;

/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? sha = null,Object? message = null,Object? author = null,Object? at = null,}) {
  return _then(GhEvent_Commit(
sha: null == sha ? _self.sha : sha // ignore: cast_nullable_to_non_nullable
as String,message: null == message ? _self.message : message // ignore: cast_nullable_to_non_nullable
as String,author: null == author ? _self.author : author // ignore: cast_nullable_to_non_nullable
as String,at: null == at ? _self.at : at // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class GhEvent_Note extends GhEvent {
  const GhEvent_Note({required this.kind, required this.actor, required this.text, required this.at, this.label}): super._();
  

/// GitHub's name for what happened, like `labeled`.
 final  String kind;
 final  GhUser actor;
 final  String text;
@override final  String at;
/// For labels: the label, drawn after the text.
 final  GhLabel? label;

/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$GhEvent_NoteCopyWith<GhEvent_Note> get copyWith => _$GhEvent_NoteCopyWithImpl<GhEvent_Note>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is GhEvent_Note&&(identical(other.kind, kind) || other.kind == kind)&&(identical(other.actor, actor) || other.actor == actor)&&(identical(other.text, text) || other.text == text)&&(identical(other.at, at) || other.at == at)&&(identical(other.label, label) || other.label == label));
}


@override
int get hashCode => Object.hash(runtimeType,kind,actor,text,at,label);

@override
String toString() {
  return 'GhEvent.note(kind: $kind, actor: $actor, text: $text, at: $at, label: $label)';
}


}

/// @nodoc
abstract mixin class $GhEvent_NoteCopyWith<$Res> implements $GhEventCopyWith<$Res> {
  factory $GhEvent_NoteCopyWith(GhEvent_Note value, $Res Function(GhEvent_Note) _then) = _$GhEvent_NoteCopyWithImpl;
@override @useResult
$Res call({
 String kind, GhUser actor, String text, String at, GhLabel? label
});




}
/// @nodoc
class _$GhEvent_NoteCopyWithImpl<$Res>
    implements $GhEvent_NoteCopyWith<$Res> {
  _$GhEvent_NoteCopyWithImpl(this._self, this._then);

  final GhEvent_Note _self;
  final $Res Function(GhEvent_Note) _then;

/// Create a copy of GhEvent
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? kind = null,Object? actor = null,Object? text = null,Object? at = null,Object? label = freezed,}) {
  return _then(GhEvent_Note(
kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as String,actor: null == actor ? _self.actor : actor // ignore: cast_nullable_to_non_nullable
as GhUser,text: null == text ? _self.text : text // ignore: cast_nullable_to_non_nullable
as String,at: null == at ? _self.at : at // ignore: cast_nullable_to_non_nullable
as String,label: freezed == label ? _self.label : label // ignore: cast_nullable_to_non_nullable
as GhLabel?,
  ));
}


}

// dart format on
