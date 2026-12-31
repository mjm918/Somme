// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'auto_chat.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ChatEventDto {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'ChatEventDto()';
}


}

/// @nodoc
class $ChatEventDtoCopyWith<$Res>  {
$ChatEventDtoCopyWith(ChatEventDto _, $Res Function(ChatEventDto) __);
}


/// Adds pattern-matching-related methods to [ChatEventDto].
extension ChatEventDtoPatterns on ChatEventDto {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( ChatEventDto_Words value)?  words,TResult Function( ChatEventDto_Calling value)?  calling,TResult Function( ChatEventDto_Said value)?  said,TResult Function( ChatEventDto_Doing value)?  doing,TResult Function( ChatEventDto_Done value)?  done,TResult Function( ChatEventDto_Todos value)?  todos,TResult Function( ChatEventDto_Kept value)?  kept,TResult Function( ChatEventDto_Approve value)?  approve,TResult Function( ChatEventDto_Guard value)?  guard,TResult Function( ChatEventDto_Question value)?  question,TResult Function( ChatEventDto_Draft value)?  draft,TResult Function( ChatEventDto_Ended value)?  ended,required TResult orElse(),}){
final _that = this;
switch (_that) {
case ChatEventDto_Words() when words != null:
return words(_that);case ChatEventDto_Calling() when calling != null:
return calling(_that);case ChatEventDto_Said() when said != null:
return said(_that);case ChatEventDto_Doing() when doing != null:
return doing(_that);case ChatEventDto_Done() when done != null:
return done(_that);case ChatEventDto_Todos() when todos != null:
return todos(_that);case ChatEventDto_Kept() when kept != null:
return kept(_that);case ChatEventDto_Approve() when approve != null:
return approve(_that);case ChatEventDto_Guard() when guard != null:
return guard(_that);case ChatEventDto_Question() when question != null:
return question(_that);case ChatEventDto_Draft() when draft != null:
return draft(_that);case ChatEventDto_Ended() when ended != null:
return ended(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( ChatEventDto_Words value)  words,required TResult Function( ChatEventDto_Calling value)  calling,required TResult Function( ChatEventDto_Said value)  said,required TResult Function( ChatEventDto_Doing value)  doing,required TResult Function( ChatEventDto_Done value)  done,required TResult Function( ChatEventDto_Todos value)  todos,required TResult Function( ChatEventDto_Kept value)  kept,required TResult Function( ChatEventDto_Approve value)  approve,required TResult Function( ChatEventDto_Guard value)  guard,required TResult Function( ChatEventDto_Question value)  question,required TResult Function( ChatEventDto_Draft value)  draft,required TResult Function( ChatEventDto_Ended value)  ended,}){
final _that = this;
switch (_that) {
case ChatEventDto_Words():
return words(_that);case ChatEventDto_Calling():
return calling(_that);case ChatEventDto_Said():
return said(_that);case ChatEventDto_Doing():
return doing(_that);case ChatEventDto_Done():
return done(_that);case ChatEventDto_Todos():
return todos(_that);case ChatEventDto_Kept():
return kept(_that);case ChatEventDto_Approve():
return approve(_that);case ChatEventDto_Guard():
return guard(_that);case ChatEventDto_Question():
return question(_that);case ChatEventDto_Draft():
return draft(_that);case ChatEventDto_Ended():
return ended(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( ChatEventDto_Words value)?  words,TResult? Function( ChatEventDto_Calling value)?  calling,TResult? Function( ChatEventDto_Said value)?  said,TResult? Function( ChatEventDto_Doing value)?  doing,TResult? Function( ChatEventDto_Done value)?  done,TResult? Function( ChatEventDto_Todos value)?  todos,TResult? Function( ChatEventDto_Kept value)?  kept,TResult? Function( ChatEventDto_Approve value)?  approve,TResult? Function( ChatEventDto_Guard value)?  guard,TResult? Function( ChatEventDto_Question value)?  question,TResult? Function( ChatEventDto_Draft value)?  draft,TResult? Function( ChatEventDto_Ended value)?  ended,}){
final _that = this;
switch (_that) {
case ChatEventDto_Words() when words != null:
return words(_that);case ChatEventDto_Calling() when calling != null:
return calling(_that);case ChatEventDto_Said() when said != null:
return said(_that);case ChatEventDto_Doing() when doing != null:
return doing(_that);case ChatEventDto_Done() when done != null:
return done(_that);case ChatEventDto_Todos() when todos != null:
return todos(_that);case ChatEventDto_Kept() when kept != null:
return kept(_that);case ChatEventDto_Approve() when approve != null:
return approve(_that);case ChatEventDto_Guard() when guard != null:
return guard(_that);case ChatEventDto_Question() when question != null:
return question(_that);case ChatEventDto_Draft() when draft != null:
return draft(_that);case ChatEventDto_Ended() when ended != null:
return ended(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String field0)?  words,TResult Function( String field0)?  calling,TResult Function( String field0)?  said,TResult Function( String id,  String name,  String line)?  doing,TResult Function( String id,  String result)?  done,TResult Function( List<ChatTodoDto> field0)?  todos,TResult Function( ChatKeptDto field0)?  kept,TResult Function( int id,  String title,  String place,  String detail,  String why,  bool forGood)?  approve,TResult Function( int id,  String host,  String script,  String reason)?  guard,TResult Function( int id,  String question,  String details,  List<String> choices)?  question,TResult Function( String document,  String change,  bool reshaped)?  draft,TResult Function( String? error)?  ended,required TResult orElse(),}) {final _that = this;
switch (_that) {
case ChatEventDto_Words() when words != null:
return words(_that.field0);case ChatEventDto_Calling() when calling != null:
return calling(_that.field0);case ChatEventDto_Said() when said != null:
return said(_that.field0);case ChatEventDto_Doing() when doing != null:
return doing(_that.id,_that.name,_that.line);case ChatEventDto_Done() when done != null:
return done(_that.id,_that.result);case ChatEventDto_Todos() when todos != null:
return todos(_that.field0);case ChatEventDto_Kept() when kept != null:
return kept(_that.field0);case ChatEventDto_Approve() when approve != null:
return approve(_that.id,_that.title,_that.place,_that.detail,_that.why,_that.forGood);case ChatEventDto_Guard() when guard != null:
return guard(_that.id,_that.host,_that.script,_that.reason);case ChatEventDto_Question() when question != null:
return question(_that.id,_that.question,_that.details,_that.choices);case ChatEventDto_Draft() when draft != null:
return draft(_that.document,_that.change,_that.reshaped);case ChatEventDto_Ended() when ended != null:
return ended(_that.error);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String field0)  words,required TResult Function( String field0)  calling,required TResult Function( String field0)  said,required TResult Function( String id,  String name,  String line)  doing,required TResult Function( String id,  String result)  done,required TResult Function( List<ChatTodoDto> field0)  todos,required TResult Function( ChatKeptDto field0)  kept,required TResult Function( int id,  String title,  String place,  String detail,  String why,  bool forGood)  approve,required TResult Function( int id,  String host,  String script,  String reason)  guard,required TResult Function( int id,  String question,  String details,  List<String> choices)  question,required TResult Function( String document,  String change,  bool reshaped)  draft,required TResult Function( String? error)  ended,}) {final _that = this;
switch (_that) {
case ChatEventDto_Words():
return words(_that.field0);case ChatEventDto_Calling():
return calling(_that.field0);case ChatEventDto_Said():
return said(_that.field0);case ChatEventDto_Doing():
return doing(_that.id,_that.name,_that.line);case ChatEventDto_Done():
return done(_that.id,_that.result);case ChatEventDto_Todos():
return todos(_that.field0);case ChatEventDto_Kept():
return kept(_that.field0);case ChatEventDto_Approve():
return approve(_that.id,_that.title,_that.place,_that.detail,_that.why,_that.forGood);case ChatEventDto_Guard():
return guard(_that.id,_that.host,_that.script,_that.reason);case ChatEventDto_Question():
return question(_that.id,_that.question,_that.details,_that.choices);case ChatEventDto_Draft():
return draft(_that.document,_that.change,_that.reshaped);case ChatEventDto_Ended():
return ended(_that.error);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String field0)?  words,TResult? Function( String field0)?  calling,TResult? Function( String field0)?  said,TResult? Function( String id,  String name,  String line)?  doing,TResult? Function( String id,  String result)?  done,TResult? Function( List<ChatTodoDto> field0)?  todos,TResult? Function( ChatKeptDto field0)?  kept,TResult? Function( int id,  String title,  String place,  String detail,  String why,  bool forGood)?  approve,TResult? Function( int id,  String host,  String script,  String reason)?  guard,TResult? Function( int id,  String question,  String details,  List<String> choices)?  question,TResult? Function( String document,  String change,  bool reshaped)?  draft,TResult? Function( String? error)?  ended,}) {final _that = this;
switch (_that) {
case ChatEventDto_Words() when words != null:
return words(_that.field0);case ChatEventDto_Calling() when calling != null:
return calling(_that.field0);case ChatEventDto_Said() when said != null:
return said(_that.field0);case ChatEventDto_Doing() when doing != null:
return doing(_that.id,_that.name,_that.line);case ChatEventDto_Done() when done != null:
return done(_that.id,_that.result);case ChatEventDto_Todos() when todos != null:
return todos(_that.field0);case ChatEventDto_Kept() when kept != null:
return kept(_that.field0);case ChatEventDto_Approve() when approve != null:
return approve(_that.id,_that.title,_that.place,_that.detail,_that.why,_that.forGood);case ChatEventDto_Guard() when guard != null:
return guard(_that.id,_that.host,_that.script,_that.reason);case ChatEventDto_Question() when question != null:
return question(_that.id,_that.question,_that.details,_that.choices);case ChatEventDto_Draft() when draft != null:
return draft(_that.document,_that.change,_that.reshaped);case ChatEventDto_Ended() when ended != null:
return ended(_that.error);case _:
  return null;

}
}

}

/// @nodoc


class ChatEventDto_Words extends ChatEventDto {
  const ChatEventDto_Words(this.field0): super._();
  

 final  String field0;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_WordsCopyWith<ChatEventDto_Words> get copyWith => _$ChatEventDto_WordsCopyWithImpl<ChatEventDto_Words>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Words&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'ChatEventDto.words(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_WordsCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_WordsCopyWith(ChatEventDto_Words value, $Res Function(ChatEventDto_Words) _then) = _$ChatEventDto_WordsCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$ChatEventDto_WordsCopyWithImpl<$Res>
    implements $ChatEventDto_WordsCopyWith<$Res> {
  _$ChatEventDto_WordsCopyWithImpl(this._self, this._then);

  final ChatEventDto_Words _self;
  final $Res Function(ChatEventDto_Words) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(ChatEventDto_Words(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class ChatEventDto_Calling extends ChatEventDto {
  const ChatEventDto_Calling(this.field0): super._();
  

 final  String field0;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_CallingCopyWith<ChatEventDto_Calling> get copyWith => _$ChatEventDto_CallingCopyWithImpl<ChatEventDto_Calling>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Calling&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'ChatEventDto.calling(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_CallingCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_CallingCopyWith(ChatEventDto_Calling value, $Res Function(ChatEventDto_Calling) _then) = _$ChatEventDto_CallingCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$ChatEventDto_CallingCopyWithImpl<$Res>
    implements $ChatEventDto_CallingCopyWith<$Res> {
  _$ChatEventDto_CallingCopyWithImpl(this._self, this._then);

  final ChatEventDto_Calling _self;
  final $Res Function(ChatEventDto_Calling) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(ChatEventDto_Calling(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class ChatEventDto_Said extends ChatEventDto {
  const ChatEventDto_Said(this.field0): super._();
  

 final  String field0;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_SaidCopyWith<ChatEventDto_Said> get copyWith => _$ChatEventDto_SaidCopyWithImpl<ChatEventDto_Said>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Said&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'ChatEventDto.said(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_SaidCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_SaidCopyWith(ChatEventDto_Said value, $Res Function(ChatEventDto_Said) _then) = _$ChatEventDto_SaidCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$ChatEventDto_SaidCopyWithImpl<$Res>
    implements $ChatEventDto_SaidCopyWith<$Res> {
  _$ChatEventDto_SaidCopyWithImpl(this._self, this._then);

  final ChatEventDto_Said _self;
  final $Res Function(ChatEventDto_Said) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(ChatEventDto_Said(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class ChatEventDto_Doing extends ChatEventDto {
  const ChatEventDto_Doing({required this.id, required this.name, required this.line}): super._();
  

 final  String id;
 final  String name;
 final  String line;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_DoingCopyWith<ChatEventDto_Doing> get copyWith => _$ChatEventDto_DoingCopyWithImpl<ChatEventDto_Doing>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Doing&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.line, line) || other.line == line));
}


@override
int get hashCode => Object.hash(runtimeType,id,name,line);

@override
String toString() {
  return 'ChatEventDto.doing(id: $id, name: $name, line: $line)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_DoingCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_DoingCopyWith(ChatEventDto_Doing value, $Res Function(ChatEventDto_Doing) _then) = _$ChatEventDto_DoingCopyWithImpl;
@useResult
$Res call({
 String id, String name, String line
});




}
/// @nodoc
class _$ChatEventDto_DoingCopyWithImpl<$Res>
    implements $ChatEventDto_DoingCopyWith<$Res> {
  _$ChatEventDto_DoingCopyWithImpl(this._self, this._then);

  final ChatEventDto_Doing _self;
  final $Res Function(ChatEventDto_Doing) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? line = null,}) {
  return _then(ChatEventDto_Doing(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,line: null == line ? _self.line : line // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class ChatEventDto_Done extends ChatEventDto {
  const ChatEventDto_Done({required this.id, required this.result}): super._();
  

 final  String id;
 final  String result;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_DoneCopyWith<ChatEventDto_Done> get copyWith => _$ChatEventDto_DoneCopyWithImpl<ChatEventDto_Done>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Done&&(identical(other.id, id) || other.id == id)&&(identical(other.result, result) || other.result == result));
}


@override
int get hashCode => Object.hash(runtimeType,id,result);

@override
String toString() {
  return 'ChatEventDto.done(id: $id, result: $result)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_DoneCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_DoneCopyWith(ChatEventDto_Done value, $Res Function(ChatEventDto_Done) _then) = _$ChatEventDto_DoneCopyWithImpl;
@useResult
$Res call({
 String id, String result
});




}
/// @nodoc
class _$ChatEventDto_DoneCopyWithImpl<$Res>
    implements $ChatEventDto_DoneCopyWith<$Res> {
  _$ChatEventDto_DoneCopyWithImpl(this._self, this._then);

  final ChatEventDto_Done _self;
  final $Res Function(ChatEventDto_Done) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? result = null,}) {
  return _then(ChatEventDto_Done(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,result: null == result ? _self.result : result // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class ChatEventDto_Todos extends ChatEventDto {
  const ChatEventDto_Todos( List<ChatTodoDto> field0): _field0 = field0,super._();
  

 final  List<ChatTodoDto> _field0;
 List<ChatTodoDto> get field0 {
  if (_field0 is EqualUnmodifiableListView) return _field0;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_field0);
}


/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_TodosCopyWith<ChatEventDto_Todos> get copyWith => _$ChatEventDto_TodosCopyWithImpl<ChatEventDto_Todos>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Todos&&const DeepCollectionEquality().equals(other._field0, _field0));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(_field0));

@override
String toString() {
  return 'ChatEventDto.todos(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_TodosCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_TodosCopyWith(ChatEventDto_Todos value, $Res Function(ChatEventDto_Todos) _then) = _$ChatEventDto_TodosCopyWithImpl;
@useResult
$Res call({
 List<ChatTodoDto> field0
});




}
/// @nodoc
class _$ChatEventDto_TodosCopyWithImpl<$Res>
    implements $ChatEventDto_TodosCopyWith<$Res> {
  _$ChatEventDto_TodosCopyWithImpl(this._self, this._then);

  final ChatEventDto_Todos _self;
  final $Res Function(ChatEventDto_Todos) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(ChatEventDto_Todos(
null == field0 ? _self._field0 : field0 // ignore: cast_nullable_to_non_nullable
as List<ChatTodoDto>,
  ));
}


}

/// @nodoc


class ChatEventDto_Kept extends ChatEventDto {
  const ChatEventDto_Kept(this.field0): super._();
  

 final  ChatKeptDto field0;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_KeptCopyWith<ChatEventDto_Kept> get copyWith => _$ChatEventDto_KeptCopyWithImpl<ChatEventDto_Kept>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Kept&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'ChatEventDto.kept(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_KeptCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_KeptCopyWith(ChatEventDto_Kept value, $Res Function(ChatEventDto_Kept) _then) = _$ChatEventDto_KeptCopyWithImpl;
@useResult
$Res call({
 ChatKeptDto field0
});




}
/// @nodoc
class _$ChatEventDto_KeptCopyWithImpl<$Res>
    implements $ChatEventDto_KeptCopyWith<$Res> {
  _$ChatEventDto_KeptCopyWithImpl(this._self, this._then);

  final ChatEventDto_Kept _self;
  final $Res Function(ChatEventDto_Kept) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(ChatEventDto_Kept(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as ChatKeptDto,
  ));
}


}

/// @nodoc


class ChatEventDto_Approve extends ChatEventDto {
  const ChatEventDto_Approve({required this.id, required this.title, required this.place, required this.detail, required this.why, required this.forGood}): super._();
  

 final  int id;
 final  String title;
 final  String place;
 final  String detail;
 final  String why;
 final  bool forGood;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_ApproveCopyWith<ChatEventDto_Approve> get copyWith => _$ChatEventDto_ApproveCopyWithImpl<ChatEventDto_Approve>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Approve&&(identical(other.id, id) || other.id == id)&&(identical(other.title, title) || other.title == title)&&(identical(other.place, place) || other.place == place)&&(identical(other.detail, detail) || other.detail == detail)&&(identical(other.why, why) || other.why == why)&&(identical(other.forGood, forGood) || other.forGood == forGood));
}


@override
int get hashCode => Object.hash(runtimeType,id,title,place,detail,why,forGood);

@override
String toString() {
  return 'ChatEventDto.approve(id: $id, title: $title, place: $place, detail: $detail, why: $why, forGood: $forGood)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_ApproveCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_ApproveCopyWith(ChatEventDto_Approve value, $Res Function(ChatEventDto_Approve) _then) = _$ChatEventDto_ApproveCopyWithImpl;
@useResult
$Res call({
 int id, String title, String place, String detail, String why, bool forGood
});




}
/// @nodoc
class _$ChatEventDto_ApproveCopyWithImpl<$Res>
    implements $ChatEventDto_ApproveCopyWith<$Res> {
  _$ChatEventDto_ApproveCopyWithImpl(this._self, this._then);

  final ChatEventDto_Approve _self;
  final $Res Function(ChatEventDto_Approve) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? title = null,Object? place = null,Object? detail = null,Object? why = null,Object? forGood = null,}) {
  return _then(ChatEventDto_Approve(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,place: null == place ? _self.place : place // ignore: cast_nullable_to_non_nullable
as String,detail: null == detail ? _self.detail : detail // ignore: cast_nullable_to_non_nullable
as String,why: null == why ? _self.why : why // ignore: cast_nullable_to_non_nullable
as String,forGood: null == forGood ? _self.forGood : forGood // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class ChatEventDto_Guard extends ChatEventDto {
  const ChatEventDto_Guard({required this.id, required this.host, required this.script, required this.reason}): super._();
  

 final  int id;
 final  String host;
 final  String script;
 final  String reason;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_GuardCopyWith<ChatEventDto_Guard> get copyWith => _$ChatEventDto_GuardCopyWithImpl<ChatEventDto_Guard>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Guard&&(identical(other.id, id) || other.id == id)&&(identical(other.host, host) || other.host == host)&&(identical(other.script, script) || other.script == script)&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode => Object.hash(runtimeType,id,host,script,reason);

@override
String toString() {
  return 'ChatEventDto.guard(id: $id, host: $host, script: $script, reason: $reason)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_GuardCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_GuardCopyWith(ChatEventDto_Guard value, $Res Function(ChatEventDto_Guard) _then) = _$ChatEventDto_GuardCopyWithImpl;
@useResult
$Res call({
 int id, String host, String script, String reason
});




}
/// @nodoc
class _$ChatEventDto_GuardCopyWithImpl<$Res>
    implements $ChatEventDto_GuardCopyWith<$Res> {
  _$ChatEventDto_GuardCopyWithImpl(this._self, this._then);

  final ChatEventDto_Guard _self;
  final $Res Function(ChatEventDto_Guard) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? host = null,Object? script = null,Object? reason = null,}) {
  return _then(ChatEventDto_Guard(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,host: null == host ? _self.host : host // ignore: cast_nullable_to_non_nullable
as String,script: null == script ? _self.script : script // ignore: cast_nullable_to_non_nullable
as String,reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class ChatEventDto_Question extends ChatEventDto {
  const ChatEventDto_Question({required this.id, required this.question, required this.details, required  List<String> choices}): _choices = choices,super._();
  

 final  int id;
 final  String question;
 final  String details;
 final  List<String> _choices;
 List<String> get choices {
  if (_choices is EqualUnmodifiableListView) return _choices;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_choices);
}


/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_QuestionCopyWith<ChatEventDto_Question> get copyWith => _$ChatEventDto_QuestionCopyWithImpl<ChatEventDto_Question>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Question&&(identical(other.id, id) || other.id == id)&&(identical(other.question, question) || other.question == question)&&(identical(other.details, details) || other.details == details)&&const DeepCollectionEquality().equals(other._choices, _choices));
}


@override
int get hashCode => Object.hash(runtimeType,id,question,details,const DeepCollectionEquality().hash(_choices));

@override
String toString() {
  return 'ChatEventDto.question(id: $id, question: $question, details: $details, choices: $choices)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_QuestionCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_QuestionCopyWith(ChatEventDto_Question value, $Res Function(ChatEventDto_Question) _then) = _$ChatEventDto_QuestionCopyWithImpl;
@useResult
$Res call({
 int id, String question, String details, List<String> choices
});




}
/// @nodoc
class _$ChatEventDto_QuestionCopyWithImpl<$Res>
    implements $ChatEventDto_QuestionCopyWith<$Res> {
  _$ChatEventDto_QuestionCopyWithImpl(this._self, this._then);

  final ChatEventDto_Question _self;
  final $Res Function(ChatEventDto_Question) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? question = null,Object? details = null,Object? choices = null,}) {
  return _then(ChatEventDto_Question(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,question: null == question ? _self.question : question // ignore: cast_nullable_to_non_nullable
as String,details: null == details ? _self.details : details // ignore: cast_nullable_to_non_nullable
as String,choices: null == choices ? _self._choices : choices // ignore: cast_nullable_to_non_nullable
as List<String>,
  ));
}


}

/// @nodoc


class ChatEventDto_Draft extends ChatEventDto {
  const ChatEventDto_Draft({required this.document, required this.change, required this.reshaped}): super._();
  

 final  String document;
 final  String change;
 final  bool reshaped;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_DraftCopyWith<ChatEventDto_Draft> get copyWith => _$ChatEventDto_DraftCopyWithImpl<ChatEventDto_Draft>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Draft&&(identical(other.document, document) || other.document == document)&&(identical(other.change, change) || other.change == change)&&(identical(other.reshaped, reshaped) || other.reshaped == reshaped));
}


@override
int get hashCode => Object.hash(runtimeType,document,change,reshaped);

@override
String toString() {
  return 'ChatEventDto.draft(document: $document, change: $change, reshaped: $reshaped)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_DraftCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_DraftCopyWith(ChatEventDto_Draft value, $Res Function(ChatEventDto_Draft) _then) = _$ChatEventDto_DraftCopyWithImpl;
@useResult
$Res call({
 String document, String change, bool reshaped
});




}
/// @nodoc
class _$ChatEventDto_DraftCopyWithImpl<$Res>
    implements $ChatEventDto_DraftCopyWith<$Res> {
  _$ChatEventDto_DraftCopyWithImpl(this._self, this._then);

  final ChatEventDto_Draft _self;
  final $Res Function(ChatEventDto_Draft) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? document = null,Object? change = null,Object? reshaped = null,}) {
  return _then(ChatEventDto_Draft(
document: null == document ? _self.document : document // ignore: cast_nullable_to_non_nullable
as String,change: null == change ? _self.change : change // ignore: cast_nullable_to_non_nullable
as String,reshaped: null == reshaped ? _self.reshaped : reshaped // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class ChatEventDto_Ended extends ChatEventDto {
  const ChatEventDto_Ended({this.error}): super._();
  

 final  String? error;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatEventDto_EndedCopyWith<ChatEventDto_Ended> get copyWith => _$ChatEventDto_EndedCopyWithImpl<ChatEventDto_Ended>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatEventDto_Ended&&(identical(other.error, error) || other.error == error));
}


@override
int get hashCode => Object.hash(runtimeType,error);

@override
String toString() {
  return 'ChatEventDto.ended(error: $error)';
}


}

/// @nodoc
abstract mixin class $ChatEventDto_EndedCopyWith<$Res> implements $ChatEventDtoCopyWith<$Res> {
  factory $ChatEventDto_EndedCopyWith(ChatEventDto_Ended value, $Res Function(ChatEventDto_Ended) _then) = _$ChatEventDto_EndedCopyWithImpl;
@useResult
$Res call({
 String? error
});




}
/// @nodoc
class _$ChatEventDto_EndedCopyWithImpl<$Res>
    implements $ChatEventDto_EndedCopyWith<$Res> {
  _$ChatEventDto_EndedCopyWithImpl(this._self, this._then);

  final ChatEventDto_Ended _self;
  final $Res Function(ChatEventDto_Ended) _then;

/// Create a copy of ChatEventDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? error = freezed,}) {
  return _then(ChatEventDto_Ended(
error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

// dart format on
