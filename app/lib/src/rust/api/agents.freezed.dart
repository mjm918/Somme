// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'agents.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$AgentsEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AgentsEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AgentsEvent()';
}


}

/// @nodoc
class $AgentsEventCopyWith<$Res>  {
$AgentsEventCopyWith(AgentsEvent _, $Res Function(AgentsEvent) __);
}


/// Adds pattern-matching-related methods to [AgentsEvent].
extension AgentsEventPatterns on AgentsEvent {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( AgentsEvent_Changed value)?  changed,TResult Function( AgentsEvent_Settings value)?  settings,TResult Function( AgentsEvent_Ask value)?  ask,TResult Function( AgentsEvent_Answered value)?  answered,TResult Function( AgentsEvent_Board value)?  board,TResult Function( AgentsEvent_Added value)?  added,required TResult orElse(),}){
final _that = this;
switch (_that) {
case AgentsEvent_Changed() when changed != null:
return changed(_that);case AgentsEvent_Settings() when settings != null:
return settings(_that);case AgentsEvent_Ask() when ask != null:
return ask(_that);case AgentsEvent_Answered() when answered != null:
return answered(_that);case AgentsEvent_Board() when board != null:
return board(_that);case AgentsEvent_Added() when added != null:
return added(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( AgentsEvent_Changed value)  changed,required TResult Function( AgentsEvent_Settings value)  settings,required TResult Function( AgentsEvent_Ask value)  ask,required TResult Function( AgentsEvent_Answered value)  answered,required TResult Function( AgentsEvent_Board value)  board,required TResult Function( AgentsEvent_Added value)  added,}){
final _that = this;
switch (_that) {
case AgentsEvent_Changed():
return changed(_that);case AgentsEvent_Settings():
return settings(_that);case AgentsEvent_Ask():
return ask(_that);case AgentsEvent_Answered():
return answered(_that);case AgentsEvent_Board():
return board(_that);case AgentsEvent_Added():
return added(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( AgentsEvent_Changed value)?  changed,TResult? Function( AgentsEvent_Settings value)?  settings,TResult? Function( AgentsEvent_Ask value)?  ask,TResult? Function( AgentsEvent_Answered value)?  answered,TResult? Function( AgentsEvent_Board value)?  board,TResult? Function( AgentsEvent_Added value)?  added,}){
final _that = this;
switch (_that) {
case AgentsEvent_Changed() when changed != null:
return changed(_that);case AgentsEvent_Settings() when settings != null:
return settings(_that);case AgentsEvent_Ask() when ask != null:
return ask(_that);case AgentsEvent_Answered() when answered != null:
return answered(_that);case AgentsEvent_Board() when board != null:
return board(_that);case AgentsEvent_Added() when added != null:
return added(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  changed,TResult Function()?  settings,TResult Function( GuardAskDto field0)?  ask,TResult Function( int id,  bool allow,  String by)?  answered,TResult Function( AgentBoardDto field0)?  board,TResult Function()?  added,required TResult orElse(),}) {final _that = this;
switch (_that) {
case AgentsEvent_Changed() when changed != null:
return changed();case AgentsEvent_Settings() when settings != null:
return settings();case AgentsEvent_Ask() when ask != null:
return ask(_that.field0);case AgentsEvent_Answered() when answered != null:
return answered(_that.id,_that.allow,_that.by);case AgentsEvent_Board() when board != null:
return board(_that.field0);case AgentsEvent_Added() when added != null:
return added();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  changed,required TResult Function()  settings,required TResult Function( GuardAskDto field0)  ask,required TResult Function( int id,  bool allow,  String by)  answered,required TResult Function( AgentBoardDto field0)  board,required TResult Function()  added,}) {final _that = this;
switch (_that) {
case AgentsEvent_Changed():
return changed();case AgentsEvent_Settings():
return settings();case AgentsEvent_Ask():
return ask(_that.field0);case AgentsEvent_Answered():
return answered(_that.id,_that.allow,_that.by);case AgentsEvent_Board():
return board(_that.field0);case AgentsEvent_Added():
return added();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  changed,TResult? Function()?  settings,TResult? Function( GuardAskDto field0)?  ask,TResult? Function( int id,  bool allow,  String by)?  answered,TResult? Function( AgentBoardDto field0)?  board,TResult? Function()?  added,}) {final _that = this;
switch (_that) {
case AgentsEvent_Changed() when changed != null:
return changed();case AgentsEvent_Settings() when settings != null:
return settings();case AgentsEvent_Ask() when ask != null:
return ask(_that.field0);case AgentsEvent_Answered() when answered != null:
return answered(_that.id,_that.allow,_that.by);case AgentsEvent_Board() when board != null:
return board(_that.field0);case AgentsEvent_Added() when added != null:
return added();case _:
  return null;

}
}

}

/// @nodoc


class AgentsEvent_Changed extends AgentsEvent {
  const AgentsEvent_Changed(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AgentsEvent_Changed);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AgentsEvent.changed()';
}


}




/// @nodoc


class AgentsEvent_Settings extends AgentsEvent {
  const AgentsEvent_Settings(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AgentsEvent_Settings);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AgentsEvent.settings()';
}


}




/// @nodoc


class AgentsEvent_Ask extends AgentsEvent {
  const AgentsEvent_Ask(this.field0): super._();
  

 final  GuardAskDto field0;

/// Create a copy of AgentsEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AgentsEvent_AskCopyWith<AgentsEvent_Ask> get copyWith => _$AgentsEvent_AskCopyWithImpl<AgentsEvent_Ask>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AgentsEvent_Ask&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'AgentsEvent.ask(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AgentsEvent_AskCopyWith<$Res> implements $AgentsEventCopyWith<$Res> {
  factory $AgentsEvent_AskCopyWith(AgentsEvent_Ask value, $Res Function(AgentsEvent_Ask) _then) = _$AgentsEvent_AskCopyWithImpl;
@useResult
$Res call({
 GuardAskDto field0
});




}
/// @nodoc
class _$AgentsEvent_AskCopyWithImpl<$Res>
    implements $AgentsEvent_AskCopyWith<$Res> {
  _$AgentsEvent_AskCopyWithImpl(this._self, this._then);

  final AgentsEvent_Ask _self;
  final $Res Function(AgentsEvent_Ask) _then;

/// Create a copy of AgentsEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AgentsEvent_Ask(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as GuardAskDto,
  ));
}


}

/// @nodoc


class AgentsEvent_Answered extends AgentsEvent {
  const AgentsEvent_Answered({required this.id, required this.allow, required this.by}): super._();
  

 final  int id;
 final  bool allow;
 final  String by;

/// Create a copy of AgentsEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AgentsEvent_AnsweredCopyWith<AgentsEvent_Answered> get copyWith => _$AgentsEvent_AnsweredCopyWithImpl<AgentsEvent_Answered>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AgentsEvent_Answered&&(identical(other.id, id) || other.id == id)&&(identical(other.allow, allow) || other.allow == allow)&&(identical(other.by, by) || other.by == by));
}


@override
int get hashCode => Object.hash(runtimeType,id,allow,by);

@override
String toString() {
  return 'AgentsEvent.answered(id: $id, allow: $allow, by: $by)';
}


}

/// @nodoc
abstract mixin class $AgentsEvent_AnsweredCopyWith<$Res> implements $AgentsEventCopyWith<$Res> {
  factory $AgentsEvent_AnsweredCopyWith(AgentsEvent_Answered value, $Res Function(AgentsEvent_Answered) _then) = _$AgentsEvent_AnsweredCopyWithImpl;
@useResult
$Res call({
 int id, bool allow, String by
});




}
/// @nodoc
class _$AgentsEvent_AnsweredCopyWithImpl<$Res>
    implements $AgentsEvent_AnsweredCopyWith<$Res> {
  _$AgentsEvent_AnsweredCopyWithImpl(this._self, this._then);

  final AgentsEvent_Answered _self;
  final $Res Function(AgentsEvent_Answered) _then;

/// Create a copy of AgentsEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? allow = null,Object? by = null,}) {
  return _then(AgentsEvent_Answered(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,allow: null == allow ? _self.allow : allow // ignore: cast_nullable_to_non_nullable
as bool,by: null == by ? _self.by : by // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class AgentsEvent_Board extends AgentsEvent {
  const AgentsEvent_Board(this.field0): super._();
  

 final  AgentBoardDto field0;

/// Create a copy of AgentsEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AgentsEvent_BoardCopyWith<AgentsEvent_Board> get copyWith => _$AgentsEvent_BoardCopyWithImpl<AgentsEvent_Board>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AgentsEvent_Board&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'AgentsEvent.board(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AgentsEvent_BoardCopyWith<$Res> implements $AgentsEventCopyWith<$Res> {
  factory $AgentsEvent_BoardCopyWith(AgentsEvent_Board value, $Res Function(AgentsEvent_Board) _then) = _$AgentsEvent_BoardCopyWithImpl;
@useResult
$Res call({
 AgentBoardDto field0
});




}
/// @nodoc
class _$AgentsEvent_BoardCopyWithImpl<$Res>
    implements $AgentsEvent_BoardCopyWith<$Res> {
  _$AgentsEvent_BoardCopyWithImpl(this._self, this._then);

  final AgentsEvent_Board _self;
  final $Res Function(AgentsEvent_Board) _then;

/// Create a copy of AgentsEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AgentsEvent_Board(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as AgentBoardDto,
  ));
}


}

/// @nodoc


class AgentsEvent_Added extends AgentsEvent {
  const AgentsEvent_Added(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AgentsEvent_Added);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AgentsEvent.added()';
}


}




// dart format on
